import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/dates/periods.dart';
import '../../core/money/money.dart';
import '../../data/db/app_database.dart';
import '../../data/db/database_provider.dart';
import '../../data/settings_repository.dart';
import '../categories/categories_repository.dart';

/// Activity search and filters. Every field is optional; empty = everything.
typedef TransactionFilter = ({
  String query,
  TransactionType? type,
  String? accountId,
  String? categoryId,
  DateRange? range,
});

const TransactionFilter noFilter = (
  query: '',
  type: null,
  accountId: null,
  categoryId: null,
  range: null,
);

extension TransactionFilterX on TransactionFilter {
  bool get isActive =>
      query.trim().isNotEmpty ||
      type != null ||
      accountId != null ||
      categoryId != null ||
      range != null;
}

/// Rows Activity loads at a time; scrolling near the end loads another page.
const activityPageSize = 200;

/// Totals over every entry matching a filter.
typedef FilterSummary = ({int count, Money spent});

/// The fields of an expense, income or transfer entry.
typedef TransactionDraft = ({
  TransactionType type,
  Money amount,
  String accountId,
  String? categoryId,
  String? toAccountId,
  DateTime occurredAt,
  String? note,
});

/// A transaction with the rows it refers to, ready for display.
typedef TransactionView = ({
  TransactionRecord tx,
  Account account,
  Account? toAccount,
  Category? category,
});

class TransactionsRepository {
  TransactionsRepository(this._db, this._settings);

  final AppDatabase _db;
  final SettingsRepository _settings;

  TransactionsCompanion _companion(TransactionDraft d) {
    final note = d.note?.trim();
    return TransactionsCompanion(
      type: Value(d.type),
      amount: Value(d.amount.minor),
      accountId: Value(d.accountId),
      toAccountId: Value(d.toAccountId),
      categoryId: Value(d.categoryId),
      occurredAt: Value(d.occurredAt),
      note: Value(note == null || note.isEmpty ? null : note),
    );
  }

  /// Saves a new entry and remembers its account as the next default.
  /// [recurringId] links an entry to the recurring rule that created it.
  Future<String> add(TransactionDraft d, {String? recurringId}) async {
    final row = await _db
        .into(_db.transactions)
        .insertReturning(
          _companion(d).copyWith(recurringId: Value(recurringId)),
        );
    await _settings.set(SettingKeys.lastAccountId, d.accountId);
    return row.id;
  }

  Future<void> update(String id, TransactionDraft d) {
    return (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
      _companion(d).copyWith(updatedAt: Value(DateTime.now())),
    );
  }

  Future<TransactionRecord?> byId(String id) => (_db.select(
    _db.transactions,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Receipts unlinked by [delete], so [restore] can link them again.
  final _unlinkedReceipts = <String, List<String>>{};

  /// Deletes and returns the row, so the caller can offer undo. Its
  /// receipts stay, unlinked.
  Future<TransactionRecord?> delete(String id) async {
    final row = await byId(id);
    if (row != null) {
      final receipts = await (_db.select(
        _db.receipts,
      )..where((r) => r.transactionId.equals(id))).get();
      if (receipts.isNotEmpty) {
        _unlinkedReceipts[id] = [for (final r in receipts) r.id];
      }
      await (_db.delete(_db.transactions)..where((t) => t.id.equals(id))).go();
    }
    return row;
  }

  /// Puts back a row removed by [delete] (same id and timestamps), with
  /// its receipts.
  Future<void> restore(TransactionRecord row) => _db.transaction(() async {
    await _db.into(_db.transactions).insert(row);
    final receipts = _unlinkedReceipts.remove(row.id);
    if (receipts != null) {
      await (_db.update(_db.receipts)
            ..where((r) => r.id.isIn(receipts) & r.transactionId.isNull()))
          .write(ReceiptsCompanion(transactionId: Value(row.id)));
    }
  });

  /// The joins every list and summary query shares: the source account,
  /// the destination account (transfers) and the category.
  List<Join<HasResultSet, dynamic>> _joins($AccountsTable toAccounts) => [
    innerJoin(
      _db.accounts,
      _db.accounts.id.equalsExp(_db.transactions.accountId),
    ),
    leftOuterJoin(
      toAccounts,
      toAccounts.id.equalsExp(_db.transactions.toAccountId),
    ),
    leftOuterJoin(
      _db.categories,
      _db.categories.id.equalsExp(_db.transactions.categoryId),
    ),
  ];

  /// [filter] as one SQL condition, or null for "everything".
  Expression<bool>? _where(
    TransactionFilter filter,
    $AccountsTable toAccounts,
  ) {
    final t = _db.transactions;
    final conditions = <Expression<bool>>[
      if (filter.type != null) t.type.equalsValue(filter.type),
      // An account matches money leaving it or (transfers) arriving in it.
      if (filter.accountId != null)
        t.accountId.equals(filter.accountId!) |
            t.toAccountId.equals(filter.accountId!),
      // Other also matches hidden categories, which count under it.
      if (filter.categoryId != null)
        countsUnderCategory(_db, t.categoryId, filter.categoryId!),
      if (filter.range != null) ...[
        t.occurredAt.isBiggerOrEqualValue(filter.range!.start),
        t.occurredAt.isSmallerThanValue(filter.range!.end),
      ],
      ?_searchCondition(filter.query, toAccounts),
    ];
    return conditions.isEmpty ? null : conditions.reduce((a, b) => a & b);
  }

  /// Newest first, with account/category joined in, narrowed by [filter].
  /// Returns at most [limit] rows; callers page by asking for a larger limit.
  Stream<List<TransactionView>> watchViews({
    TransactionFilter filter = noFilter,
    int limit = activityPageSize,
  }) {
    final toAccounts = _db.alias(_db.accounts, 'to_acc');
    final query = _db.select(_db.transactions).join(_joins(toAccounts))
      ..orderBy([
        OrderingTerm.desc(_db.transactions.occurredAt),
        OrderingTerm.desc(_db.transactions.createdAt),
      ])
      ..limit(limit);
    final where = _where(filter, toAccounts);
    if (where != null) query.where(where);
    return query.watch().map(
      (rows) => [
        for (final r in rows)
          (
            tx: r.readTable(_db.transactions),
            account: r.readTable(_db.accounts),
            toAccount: r.readTableOrNull(toAccounts),
            category: r.readTableOrNull(_db.categories),
          ),
      ],
    );
  }

  /// How many entries match [filter] and what their expenses add up to,
  /// over all matches (not just the page that is loaded).
  Stream<FilterSummary> watchSummary(TransactionFilter filter) {
    final toAccounts = _db.alias(_db.accounts, 'to_acc');
    final t = _db.transactions;
    final count = countAll();
    final spent = t.amount.sum(
      filter: t.type.equalsValue(TransactionType.expense),
    );
    final query = _db.selectOnly(t).join(_joins(toAccounts))
      ..addColumns([count, spent]);
    final where = _where(filter, toAccounts);
    if (where != null) query.where(where);
    return query.watchSingle().map(
      (r) => (count: r.read(count) ?? 0, spent: Money(r.read(spent) ?? 0)),
    );
  }

  /// Whether anything has been logged at all.
  Stream<bool> watchHasAny() {
    final count = countAll();
    return (_db.selectOnly(
      _db.transactions,
    )..addColumns([count])).watchSingle().map((r) => (r.read(count) ?? 0) > 0);
  }

  /// Matches notes, category and account names (case-insensitive), and
  /// amounts: "250" finds ৳250–৳250.99, "250.5" finds exactly ৳250.50.
  Expression<bool>? _searchCondition(String raw, $AccountsTable toAccounts) {
    final q = raw.trim();
    if (q.isEmpty) return null;
    final pattern = '%${q.toLowerCase()}%';
    Expression<bool> like(Expression<String> e) => e.lower().like(pattern);

    var text =
        like(_db.transactions.note) |
        like(_db.categories.name) |
        like(_db.accounts.name) |
        like(toAccounts.name);

    final amount = Money.tryParse(q);
    if (amount != null && amount.isPositive) {
      final a = _db.transactions.amount;
      text |= q.contains('.')
          ? a.equals(amount.minor)
          : a.isBetweenValues(amount.minor, amount.minor + 99);
    }
    return text;
  }

  /// Active categories of [kind], most used first, then by sort order —
  /// so the categories you actually use sit within reach.
  /// The same list, read once. Use this from event handlers: a one-off
  /// read of an unwatched StreamProvider never completes in Riverpod 3.
  Future<List<Category>> categoriesByUsage(CategoryKind kind) =>
      watchCategoriesByUsage(kind).first;

  /// Categories for the picker, the ones used lately first: by uses in
  /// the last 90 days, then by all-time uses, then the user's own order.
  /// So a new habit (a gym, a new bazar) moves up within weeks instead of
  /// waiting behind years of old entries.
  Stream<List<Category>> watchCategoriesByUsage(CategoryKind kind) {
    final since = DateTime.now().subtract(const Duration(days: 90));
    return _db
        .customSelect(
          'SELECT c.* FROM categories c '
          'LEFT JOIN (SELECT category_id, COUNT(*) AS uses, '
          'SUM(julianday(occurred_at) >= julianday(?)) AS recent '
          'FROM transactions GROUP BY category_id) u '
          'ON u.category_id = c.id '
          'WHERE c.kind = ? AND c.is_archived = 0 '
          'ORDER BY COALESCE(u.recent, 0) DESC, COALESCE(u.uses, 0) DESC, '
          'c.sort_order',
          variables: [
            Variable<DateTime>(since),
            Variable.withString(kind.name),
          ],
          readsFrom: {_db.categories, _db.transactions},
        )
        .watch()
        .map((rows) => [for (final r in rows) _db.categories.map(r.data)]);
  }

  /// The account to preselect: the last one used if still active,
  /// otherwise the first active account.
  /// The account to suggest for a new entry: wherever the last entry in
  /// [categoryId] went (salary → bank), else the last entry of [type]
  /// (income usually lands in one place), else [defaultAccountId].
  /// Archived accounts are skipped. Read from history, so it needs no
  /// extra setting and survives backups.
  Future<String?> suggestedAccountId({
    required TransactionType type,
    String? categoryId,
  }) async {
    Future<String?> lastWhere(Expression<bool> Function() filter) async {
      final q =
          _db.select(_db.transactions).join([
              innerJoin(
                _db.accounts,
                _db.accounts.id.equalsExp(_db.transactions.accountId),
              ),
            ])
            ..where(filter() & _db.accounts.isArchived.equals(false))
            ..orderBy([OrderingTerm.desc(_db.transactions.occurredAt)])
            ..limit(1);
      final row = await q.getSingleOrNull();
      return row?.readTable(_db.transactions).accountId;
    }

    if (type != TransactionType.transfer && categoryId != null) {
      final byCategory = await lastWhere(
        () => _db.transactions.categoryId.equals(categoryId),
      );
      if (byCategory != null) return byCategory;
    }
    final byType = await lastWhere(
      () => _db.transactions.type.equalsValue(type),
    );
    return byType ?? await defaultAccountId();
  }

  Future<String?> defaultAccountId() async {
    final last = await _settings.get(SettingKeys.lastAccountId);
    final active =
        await (_db.select(_db.accounts)
              ..where((a) => a.isArchived.equals(false))
              ..orderBy([(a) => OrderingTerm(expression: a.sortOrder)]))
            .get();
    if (active.isEmpty) return null;
    return active.any((a) => a.id == last) ? last : active.first.id;
  }
}

final transactionsRepositoryProvider = Provider<TransactionsRepository>(
  (ref) => TransactionsRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(settingsRepositoryProvider),
  ),
);

/// The latest few entries (Home "Recent").
final recentViewsProvider = StreamProvider<List<TransactionView>>(
  (ref) => ref.watch(transactionsRepositoryProvider).watchViews(limit: 5),
);

/// Whether anything has been logged (first-run states).
final hasTransactionsProvider = StreamProvider<bool>(
  (ref) => ref.watch(transactionsRepositoryProvider).watchHasAny(),
);

/// The Activity tab's current search and filters.
class ActivityFilterNotifier extends Notifier<TransactionFilter> {
  @override
  TransactionFilter build() => noFilter;

  void set(TransactionFilter filter) => state = filter;
  void clear() => state = noFilter;
}

final activityFilterProvider =
    NotifierProvider<ActivityFilterNotifier, TransactionFilter>(
      ActivityFilterNotifier.new,
    );

/// How many rows Activity has loaded. Starts at one page and resets to one
/// page whenever the filter changes.
class ActivityLimitNotifier extends Notifier<int> {
  @override
  int build() {
    ref.watch(activityFilterProvider);
    return activityPageSize;
  }

  void loadMore() => state += activityPageSize;
}

final activityLimitProvider = NotifierProvider<ActivityLimitNotifier, int>(
  ActivityLimitNotifier.new,
);

/// Activity's list: everything, or the filtered result, one or more pages.
final filteredViewsProvider = StreamProvider<List<TransactionView>>((ref) {
  final filter = ref.watch(activityFilterProvider);
  final limit = ref.watch(activityLimitProvider);
  return ref
      .watch(transactionsRepositoryProvider)
      .watchViews(filter: filter, limit: limit);
});

/// Count and spending over every match of the Activity filter.
final filteredSummaryProvider = StreamProvider<FilterSummary>((ref) {
  final filter = ref.watch(activityFilterProvider);
  return ref.watch(transactionsRepositoryProvider).watchSummary(filter);
});

final categoriesByUsageProvider =
    StreamProvider.family<List<Category>, CategoryKind>(
      (ref, kind) => ref
          .watch(transactionsRepositoryProvider)
          .watchCategoriesByUsage(kind),
    );
