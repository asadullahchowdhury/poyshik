import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poyshik/core/money/money.dart';
import 'package:poyshik/data/backup/backup_service.dart';
import 'package:poyshik/data/db/app_database.dart';
import 'package:poyshik/data/settings_repository.dart';
import 'package:poyshik/features/receipts/receipts_repository.dart';
import 'package:poyshik/features/transactions/transactions_repository.dart';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late ReceiptsRepository receipts;
  late TransactionsRepository tx;
  late String expense;
  late File photo;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('poyshik_receipts');
    db = AppDatabase(NativeDatabase.memory());
    receipts = ReceiptsRepository(db, ReceiptFiles(() async => tmp));
    tx = TransactionsRepository(db, SettingsRepository(db));
    final cash = (await db.select(db.accounts).getSingle()).id;
    final food = (await (db.select(
      db.categories,
    )..where((c) => c.systemKey.equals('food'))).getSingle()).id;
    expense = await tx.add((
      type: TransactionType.expense,
      amount: const Money.taka(850),
      accountId: cash,
      categoryId: food,
      toAccountId: null,
      occurredAt: DateTime(2026, 12, 9, 20),
      note: 'Dinner',
    ));
    // A picked photo lives in a temporary folder the system may clear.
    photo = File('${tmp.path}/picked.jpg')..writeAsBytesSync([1, 2, 3]);
  });

  tearDown(() async {
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  ReceiptDraft draft({String? note, int? taka, String? link}) => (
    note: note,
    issuedAt: DateTime(2026, 12, 9),
    amount: taka == null ? null : Money.taka(taka),
    transactionId: link,
  );

  test('keeps its own copy of the photo', () async {
    final id = await receipts.add(photo.path, draft(note: '  Pharmacy  '));
    photo.deleteSync(); // the picker's temporary file goes away
    final r = (await receipts.watchAll().first).single.receipt;
    expect(r.id, id);
    expect(r.note, 'Pharmacy');
    expect(r.fileName, isNot(contains('/')));
    expect((await receipts.files.file(r.fileName)).readAsBytesSync(), [
      1,
      2,
      3,
    ]);
  });

  test('delete removes the receipt and its photo, never the expense', () async {
    final id = await receipts.add(photo.path, draft(link: expense));
    final file = await receipts.files.file(
      (await receipts.watchAll().first).single.receipt.fileName,
    );
    await receipts.delete(id);
    expect(await receipts.watchAll().first, isEmpty);
    expect(file.existsSync(), isFalse);
    expect(await tx.byId(expense), isNotNull);
  });

  test('search matches notes and amounts', () async {
    await receipts.add(photo.path, draft(note: 'Electricity bill', taka: 1240));
    await receipts.add(photo.path, draft(note: 'Medicine'));
    Future<List<String?>> find(String q) async => [
      for (final v in await receipts.watchAll(query: q).first) v.receipt.note,
    ];
    expect(await find('electric'), ['Electricity bill']);
    expect(await find('1240'), ['Electricity bill']);
    expect(await find('rice'), isEmpty);
  });

  test('deleting an expense keeps its receipt; undo links it again', () async {
    await receipts.add(photo.path, draft(link: expense));
    final row = await tx.delete(expense);
    var r = (await receipts.watchAll().first).single;
    expect(r.receipt.transactionId, isNull, reason: 'kept, unlinked');

    await tx.restore(row!);
    r = (await receipts.watchAll().first).single;
    expect(r.receipt.transactionId, expense);
    expect(r.expense?.note, 'Dinner');
  });

  group('backups', () {
    test('carry receipt details and restore them', () async {
      await receipts.add(
        photo.path,
        draft(note: 'Dinner bill', taka: 850, link: expense),
      );
      final json = await BackupService(db).exportJson();

      final fresh = AppDatabase(NativeDatabase.memory());
      addTearDown(fresh.close);
      await BackupService(fresh).restore(json);
      final r = await fresh.select(fresh.receipts).getSingle();
      expect(
        (r.note, r.amount, r.transactionId),
        ('Dinner bill', 85000, expense),
      );
    });

    test(
      'an older backup without receipts keeps the ones on this phone',
      () async {
        // Made before receipts existed: no "receipts" section, schema v3.
        final old = (await BackupService(db).exportJson())
            .replaceFirst(RegExp(r',\s*"receipts": \[\s*\]'), '')
            .replaceFirst('"schemaVersion": 4', '"schemaVersion": 3');
        expect(old, isNot(contains('"receipts"')));

        await receipts.add(photo.path, draft(note: 'Keep me', link: expense));
        await BackupService(db).restore(old);

        final kept = await db.select(db.receipts).getSingle();
        expect(kept.note, 'Keep me');
        expect(kept.transactionId, expense, reason: 'expense is in the backup');
        expect((await receipts.files.file(kept.fileName)).existsSync(), isTrue);
      },
    );

    test('a receipt pointing at a missing expense is refused', () async {
      await receipts.add(photo.path, draft(link: expense));
      final json = (await BackupService(db).exportJson()).replaceFirst(
        '"transactionId": "$expense"',
        '"transactionId": "nope"',
      );
      expect(
        () => BackupService(db).inspect(json),
        throwsA(isA<BackupFormatException>()),
      );
      // Nothing was changed.
      expect(await db.select(db.receipts).get(), hasLength(1));
    });
  });
}
