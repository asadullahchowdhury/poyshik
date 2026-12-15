import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/app_database.dart';
import '../../data/db/database_provider.dart';

/// systemKeys of the two "Other" categories. A hidden category's amounts
/// count under its kind's Other in totals, and a deleted category's
/// entries move there, so Other itself can't be hidden or deleted.
const otherCategoryKeys = {'other_expense', 'other_income'};

extension CategoryRoles on Category {
  bool get isOther => otherCategoryKeys.contains(systemKey);
}

/// What still points at a category: entries, repeating entries,
/// favourites and a monthly limit.
typedef CategoryUsage = ({int entries, int recurring, int favourites});

/// Entries of [categoryId], and for an Other category also the entries of
/// hidden categories of its kind, which count under it. [column] is the
/// category column of the table being filtered. Use [_db.categories] in
/// the query (or readsFrom) so it updates when a category is hidden.
Expression<bool> countsUnderCategory(
  AppDatabase db,
  Expression<String> column,
  String categoryId,
) {
  final hidden = db.alias(db.categories, 'fold_hidden');
  final other = db.alias(db.categories, 'fold_other');
  final folded = db.selectOnly(hidden)
    ..addColumns([hidden.id])
    ..where(
      hidden.isArchived.equals(true) &
          existsQuery(
            db.selectOnly(other)
              ..addColumns([other.id])
              ..where(
                other.id.equals(categoryId) &
                    other.isArchived.equals(false) &
                    other.systemKey.isIn(otherCategoryKeys) &
                    other.kind.equalsExp(hidden.kind),
              ),
          ),
    );
  return column.equals(categoryId) | column.isInQuery(folded);
}

class CategoriesRepository {
  CategoriesRepository(this._db);

  final AppDatabase _db;

  /// Categories of [kind] in the user's order.
  Stream<List<Category>> watch(CategoryKind kind, {bool archived = false}) {
    return (_db.select(_db.categories)
          ..where(
            (c) => c.kind.equalsValue(kind) & c.isArchived.equals(archived),
          )
          ..orderBy([
            (c) => OrderingTerm(expression: c.sortOrder),
            (c) => OrderingTerm(expression: c.createdAt),
          ]))
        .watch();
  }

  Stream<Category?> watchOne(String id) => (_db.select(
    _db.categories,
  )..where((c) => c.id.equals(id))).watchSingleOrNull();

  Future<Category> create({
    required String name,
    required CategoryKind kind,
    required String icon,
    required int colorIndex,
  }) async {
    final maxOrder = _db.categories.sortOrder.max();
    final last =
        await (_db.selectOnly(_db.categories)
              ..addColumns([maxOrder])
              ..where(_db.categories.kind.equalsValue(kind)))
            .map((r) => r.read(maxOrder))
            .getSingle();
    return _db
        .into(_db.categories)
        .insertReturning(
          CategoriesCompanion.insert(
            name: name.trim(),
            kind: kind,
            icon: icon,
            colorIndex: Value(colorIndex),
            sortOrder: Value((last ?? -1) + 1),
          ),
        );
  }

  Future<void> update(
    String id, {
    required String name,
    required String icon,
    required int colorIndex,
  }) {
    return (_db.update(_db.categories)..where((c) => c.id.equals(id))).write(
      CategoriesCompanion(
        name: Value(name.trim()),
        icon: Value(icon),
        colorIndex: Value(colorIndex),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Hidden (archived) categories keep their transactions but leave the
  /// entry sheet; in totals their amounts count under Other. Other can be
  /// shown again but not hidden.
  Future<void> setArchived(String id, {required bool archived}) {
    var update = _db.update(_db.categories)..where((c) => c.id.equals(id));
    if (archived) {
      update = update
        ..where(
          (c) => c.systemKey.isNotIn(otherCategoryKeys) | c.systemKey.isNull(),
        );
    }
    return update.write(
      CategoriesCompanion(
        isArchived: Value(archived),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// The Other category of [kind], if the user still has it.
  Future<Category?> other(CategoryKind kind) =>
      (_db.select(_db.categories)..where(
            (c) =>
                c.kind.equalsValue(kind) & c.systemKey.isIn(otherCategoryKeys),
          ))
          .getSingleOrNull();

  Future<CategoryUsage> usage(String id) async {
    Future<int> count(
      TableInfo<Table, dynamic> table,
      GeneratedColumn<String> col,
    ) {
      final n = countAll();
      return (_db.selectOnly(table)
            ..addColumns([n])
            ..where(col.equals(id)))
          .map((r) => r.read(n)!)
          .getSingle();
    }

    return (
      entries: await count(_db.transactions, _db.transactions.categoryId),
      recurring: await count(_db.recurringRules, _db.recurringRules.categoryId),
      favourites: await count(
        _db.quickTemplates,
        _db.quickTemplates.categoryId,
      ),
    );
  }

  /// Deletes a category without losing money: its entries, repeating
  /// entries and favourites move to its kind's Other, and its monthly
  /// limit is removed. All in one transaction, so it's all or nothing.
  /// Other itself can't be deleted.
  Future<void> delete(String id) => _db.transaction(() async {
    final cat = await (_db.select(
      _db.categories,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    if (cat == null) return;
    if (cat.isOther) throw StateError('Other can\'t be deleted');
    final other = await this.other(cat.kind);
    final u = await usage(id);
    if (other == null &&
        (u.entries > 0 || u.recurring > 0 || u.favourites > 0)) {
      throw StateError('No Other category to move entries to');
    }
    if (other != null) {
      final now = DateTime.now();
      await (_db.update(
        _db.transactions,
      )..where((t) => t.categoryId.equals(id))).write(
        TransactionsCompanion(
          categoryId: Value(other.id),
          updatedAt: Value(now),
        ),
      );
      await (_db.update(
        _db.recurringRules,
      )..where((r) => r.categoryId.equals(id))).write(
        RecurringRulesCompanion(
          categoryId: Value(other.id),
          updatedAt: Value(now),
        ),
      );
      await (_db.update(
        _db.quickTemplates,
      )..where((q) => q.categoryId.equals(id))).write(
        QuickTemplatesCompanion(
          categoryId: Value(other.id),
          updatedAt: Value(now),
        ),
      );
    }
    await (_db.delete(_db.budgets)..where((b) => b.categoryId.equals(id))).go();
    await (_db.delete(_db.categories)..where((c) => c.id.equals(id))).go();
  });

  /// Saves a new order: [orderedIds] index becomes each sortOrder.
  Future<void> reorder(List<String> orderedIds) {
    return _db.batch((b) {
      for (final (i, id) in orderedIds.indexed) {
        b.update(
          _db.categories,
          CategoriesCompanion(sortOrder: Value(i)),
          where: (c) => c.id.equals(id),
        );
      }
    });
  }
}

final categoriesRepositoryProvider = Provider<CategoriesRepository>(
  (ref) => CategoriesRepository(ref.watch(appDatabaseProvider)),
);

typedef CategoryListQuery = ({CategoryKind kind, bool archived});

final categoryListProvider =
    StreamProvider.family<List<Category>, CategoryListQuery>(
      (ref, q) => ref
          .watch(categoriesRepositoryProvider)
          .watch(q.kind, archived: q.archived),
    );

final categoryProvider = StreamProvider.family<Category?, String>(
  (ref, id) => ref.watch(categoriesRepositoryProvider).watchOne(id),
);
