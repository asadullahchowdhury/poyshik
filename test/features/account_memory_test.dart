import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poyshik/core/money/money.dart';
import 'package:poyshik/data/db/app_database.dart';
import 'package:poyshik/data/settings_repository.dart';
import 'package:poyshik/features/accounts/accounts_repository.dart';
import 'package:poyshik/features/transactions/transactions_repository.dart';

void main() {
  late AppDatabase db;
  late TransactionsRepository tx;
  late String cash;
  late String bank;
  late Map<String, String> cat; // systemKey → id

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    tx = TransactionsRepository(db, SettingsRepository(db));
    cash = (await db.select(db.accounts).getSingle()).id;
    bank = (await AccountsRepository(db).create(
      name: 'Bank',
      type: AccountType.bank,
      colorIndex: 1,
      openingBalance: Money.zero,
    )).id;
    cat = {
      for (final c in await db.select(db.categories).get())
        if (c.systemKey != null) c.systemKey!: c.id,
    };
  });
  tearDown(() => db.close());

  Future<void> log(TransactionType type, String key, String account, int day) =>
      tx.add((
        type: type,
        amount: const Money.taka(100),
        accountId: account,
        categoryId: cat[key],
        toAccountId: null,
        occurredAt: DateTime(2026, 11, day),
        note: null,
      ));

  test('salary goes where salary went, food where food went', () async {
    await log(TransactionType.income, 'salary', bank, 1);
    await log(TransactionType.expense, 'food', cash, 2);
    // The last entry overall was cash, but salary still suggests bank.
    expect(
      await tx.suggestedAccountId(
        type: TransactionType.income,
        categoryId: cat['salary'],
      ),
      bank,
    );
    expect(
      await tx.suggestedAccountId(
        type: TransactionType.expense,
        categoryId: cat['food'],
      ),
      cash,
    );
  });

  test('a new category falls back to the last entry of its type', () async {
    await log(TransactionType.income, 'salary', bank, 1);
    await log(TransactionType.expense, 'food', cash, 2);
    expect(
      await tx.suggestedAccountId(
        type: TransactionType.income,
        categoryId: cat['business'],
      ),
      bank,
    );
  });

  test('archived accounts are never suggested', () async {
    await log(TransactionType.income, 'salary', bank, 1);
    await AccountsRepository(db).setArchived(bank, archived: true);
    final id = await tx.suggestedAccountId(
      type: TransactionType.income,
      categoryId: cat['salary'],
    );
    expect(id, cash);
  });

  test('with no history it uses the usual default', () async {
    expect(await tx.suggestedAccountId(type: TransactionType.expense), cash);
  });
}
