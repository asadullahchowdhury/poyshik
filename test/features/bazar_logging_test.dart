import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poyshik/core/money/money.dart';
import 'package:poyshik/data/backup/backup_service.dart';
import 'package:poyshik/data/db/app_database.dart';
import 'package:poyshik/data/settings_repository.dart';
import 'package:poyshik/features/bazar/bazar_repository.dart';
import 'package:poyshik/features/transactions/transactions_repository.dart';

/// "Log what you spent" must only count what hasn't been logged yet.
void main() {
  late AppDatabase db;
  late BazarRepository bazar;
  late TransactionsRepository tx;
  late String cash;
  late String groceries;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    bazar = BazarRepository(db);
    tx = TransactionsRepository(db, SettingsRepository(db));
    cash = (await db.select(db.accounts).get()).first.id;
    groceries = (await (db.select(
      db.categories,
    )..where((c) => c.systemKey.equals('groceries'))).getSingle()).id;
  });
  tearDown(() => db.close());

  Future<String> logExpense(int taka) => tx.add((
    type: TransactionType.expense,
    amount: Money.taka(taka),
    accountId: cash,
    categoryId: groceries,
    toAccountId: null,
    occurredAt: DateTime(2026, 12, 3, 18),
    note: 'Bazar',
  ));

  Future<Map<String, BazarItem>> items() async => {
    for (final i in await bazar.watchAll().first) i.name: i,
  };

  List<BazarItem> unlogged(Map<String, BazarItem> m) =>
      m.values.where((i) => i.isDone && i.transactionId == null).toList();

  test('a second shopping trip only logs the new items', () async {
    await bazar.addFromText('Rice 5 kg 450 taka, Oil 1 L 190 taka, Eggs');
    var m = await items();
    await bazar.setDone(m['Rice']!.id, done: true);
    await bazar.setDone(m['Oil']!.id, done: true);

    // First trip: rice + oil logged together.
    m = await items();
    expect(unlogged(m).map((i) => i.name), unorderedEquals(['Rice', 'Oil']));
    final first = await logExpense(640);
    await bazar.markLogged([for (final i in unlogged(m)) i.id], first);

    // Later: eggs bought. Only eggs are left to log.
    await bazar.setDone(m['Eggs']!.id, done: true);
    m = await items();
    expect(unlogged(m).map((i) => i.name), ['Eggs']);
    expect(m['Rice']!.transactionId, first);
  });

  test('undoing the expense makes its items unlogged again', () async {
    await bazar.addFromText('Rice, Oil');
    var m = await items();
    await bazar.setDone(m['Rice']!.id, done: true);
    await bazar.setDone(m['Oil']!.id, done: true);
    final id = await logExpense(640);
    await bazar.markLogged([m['Rice']!.id, m['Oil']!.id], id);

    await tx.delete(id); // what the snackbar's Undo does
    m = await items();
    expect(m['Rice']!.transactionId, isNull);
    expect(m['Oil']!.transactionId, isNull);
    expect(unlogged(m), hasLength(2));
  });

  test('unticking or untick-all forgets the logged expense', () async {
    await bazar.addFromText('Rice, Oil');
    var m = await items();
    await bazar.setDone(m['Rice']!.id, done: true);
    await bazar.setDone(m['Oil']!.id, done: true);
    final id = await logExpense(640);
    await bazar.markLogged([m['Rice']!.id, m['Oil']!.id], id);

    await bazar.setDone(m['Rice']!.id, done: false);
    m = await items();
    expect(m['Rice']!.transactionId, isNull);
    expect(m['Oil']!.transactionId, id);

    await bazar.untickAll();
    m = await items();
    expect(m.values.every((i) => !i.isDone && i.transactionId == null), isTrue);
  });

  test('backup keeps the logged links', () async {
    await bazar.addFromText('Rice');
    final rice = (await items())['Rice']!;
    await bazar.setDone(rice.id, done: true);
    final id = await logExpense(450);
    await bazar.markLogged([rice.id], id);

    final json = await BackupService(db).exportJson();
    final target = AppDatabase(NativeDatabase.memory());
    await BackupService(target).restore(json);
    final restored = await target.select(target.bazarItems).getSingle();
    expect(restored.transactionId, id);
    await target.close();
  });
}
