import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poyshik/core/dates/periods.dart';
import 'package:poyshik/core/money/money.dart';
import 'package:poyshik/data/db/app_database.dart';
import 'package:poyshik/data/settings_repository.dart';
import 'package:poyshik/features/budgets/budget_repository.dart';
import 'package:poyshik/features/categories/categories_repository.dart';
import 'package:poyshik/features/home/summary_repository.dart';
import 'package:poyshik/features/transactions/transactions_repository.dart';

/// Hiding a category folds its amounts into Other in totals without
/// touching its entries; deleting one moves everything to Other.
void main() {
  late AppDatabase db;
  late CategoriesRepository cats;
  late SummaryRepository summary;
  late TransactionsRepository txs;
  final november = monthRange(DateTime(2026, 11, 15));

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    cats = CategoriesRepository(db);
    summary = SummaryRepository(db);
    txs = TransactionsRepository(db, SettingsRepository(db));
  });
  tearDown(() => db.close());

  Future<Category> cat(String key) => (db.select(
    db.categories,
  )..where((c) => c.systemKey.equals(key))).getSingle();

  Future<String> spend(String categoryId, int taka, {int day = 10}) async {
    final cash = (await db.select(db.accounts).get()).first.id;
    return db
        .into(db.transactions)
        .insertReturning(
          TransactionsCompanion.insert(
            type: TransactionType.expense,
            amount: Money.taka(taka).minor,
            accountId: cash,
            categoryId: Value(categoryId),
            occurredAt: DateTime(2026, 11, day, 12),
          ),
        )
        .then((r) => r.id);
  }

  Future<Map<String?, int>> totals() async => {
    for (final t in await summary.watchCategoryTotals(november).first)
      t.category.systemKey: t.total.minor ~/ 100,
  };

  test(
    'a hidden category counts under Other, and comes back when shown',
    () async {
      final rent = await cat('rent');
      final other = await cat('other_expense');
      final food = await cat('food');
      final rentEntry = await spend(rent.id, 8000);
      await spend(other.id, 200);
      await spend(food.id, 500);

      expect(await totals(), {'rent': 8000, 'food': 500, 'other_expense': 200});

      await cats.setArchived(rent.id, archived: true);
      expect(await totals(), {'other_expense': 8200, 'food': 500});
      // Nothing was rewritten: the entry still belongs to Rent.
      expect((await txs.byId(rentEntry))!.categoryId, rent.id);

      await cats.setArchived(rent.id, archived: false);
      expect(await totals(), {'rent': 8000, 'food': 500, 'other_expense': 200});
    },
  );

  test("Other's page and Activity filter include hidden categories", () async {
    final rent = await cat('rent');
    final other = await cat('other_expense');
    await spend(rent.id, 8000);
    await spend(other.id, 200);
    await cats.setArchived(rent.id, archived: true);

    final otherEntries = await summary
        .watchCategoryEntries(other.id, november)
        .first;
    expect(
      otherEntries.map((e) => e.$2.minor ~/ 100),
      unorderedEquals([8000, 200]),
    );

    TransactionFilter only(String id) =>
        (query: '', type: null, accountId: null, categoryId: id, range: null);
    expect(await txs.watchViews(filter: only(other.id)).first, hasLength(2));
    // The hidden category's own page still shows just its own.
    expect(await txs.watchViews(filter: only(rent.id)).first, hasLength(1));
  });

  test('Other itself cannot be hidden', () async {
    final other = await cat('other_expense');
    await cats.setArchived(other.id, archived: true);
    expect((await cat('other_expense')).isArchived, isFalse);
  });

  test(
    'delete moves entries, repeating entries and favourites to Other',
    () async {
      final rent = await cat('rent');
      final other = await cat('other_expense');
      final cash = (await db.select(db.accounts).get()).first.id;
      final entry = await spend(rent.id, 8000);
      await spend(other.id, 200);
      await db
          .into(db.recurringRules)
          .insert(
            RecurringRulesCompanion.insert(
              type: TransactionType.expense,
              amount: 800000,
              accountId: cash,
              categoryId: Value(rent.id),
              frequency: RecurrenceFrequency.monthly,
              startDate: DateTime(2026, 11, 1),
              nextDue: DateTime(2026, 12, 1),
            ),
          );
      await db
          .into(db.quickTemplates)
          .insert(
            QuickTemplatesCompanion.insert(
              type: TransactionType.expense,
              amount: 800000,
              categoryId: rent.id,
            ),
          );
      await BudgetRepository(db).setCategoryLimit(rent.id, const Money.taka(9000));
      final before = await db.select(db.transactions).get();

      expect(await cats.usage(rent.id), (
        entries: 1,
        recurring: 1,
        favourites: 1,
      ));
      await cats.delete(rent.id);

      expect(await cats.watchOne(rent.id).first, isNull);
      // Same entries, same money; only the category changed.
      final after = await db.select(db.transactions).get();
      expect(after, hasLength(before.length));
      expect((await txs.byId(entry))!.categoryId, other.id);
      expect(await totals(), {'other_expense': 8200});
      expect(
        (await db.select(db.recurringRules).getSingle()).categoryId,
        other.id,
      );
      expect(
        (await db.select(db.quickTemplates).getSingle()).categoryId,
        other.id,
      );
      expect(
        await (db.select(
          db.budgets,
        )..where((b) => b.categoryId.equals(rent.id))).get(),
        isEmpty,
      );
    },
  );

  test('Other cannot be deleted', () async {
    final other = await cat('other_expense');
    await expectLater(cats.delete(other.id), throwsStateError);
    expect(await cats.watchOne(other.id).first, isNotNull);
  });
}
