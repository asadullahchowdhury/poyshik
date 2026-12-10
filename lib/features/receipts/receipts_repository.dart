import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/money/money.dart';
import '../../data/db/app_database.dart';
import '../../data/db/database_provider.dart';

/// Where receipt photos live: a folder in the app's private storage. Other
/// apps can't read it, and it is removed only with the app's data.
class ReceiptFiles {
  ReceiptFiles([Future<Directory> Function()? root])
    : _root = root ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _root;

  Future<Directory> _dir() async {
    final dir = Directory('${(await _root()).path}/receipts');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  /// Copies a picked photo in and returns its new file name. The picked
  /// file may be a temporary copy the system cleans up later.
  Future<String> keep(String sourcePath) async {
    final ext = sourcePath.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
    final name = '${newId()}.$ext';
    await File(sourcePath).copy('${(await _dir()).path}/$name');
    return name;
  }

  Future<File> file(String fileName) async =>
      File('${(await _dir()).path}/$fileName');

  Future<void> remove(String fileName) async {
    final f = await file(fileName);
    if (f.existsSync()) await f.delete();
  }
}

/// A receipt with the expense it's linked to, if any.
typedef ReceiptView = ({Receipt receipt, TransactionRecord? expense});

typedef ReceiptDraft = ({
  String? note,
  DateTime issuedAt,
  Money? amount,
  String? transactionId,
});

class ReceiptsRepository {
  ReceiptsRepository(this._db, this._files);

  final AppDatabase _db;
  final ReceiptFiles _files;

  ReceiptFiles get files => _files;

  ReceiptsCompanion _companion(ReceiptDraft d) {
    final note = d.note?.trim();
    final amount = d.amount;
    return ReceiptsCompanion(
      note: Value(note == null || note.isEmpty ? null : note),
      issuedAt: Value(d.issuedAt),
      amount: Value(amount != null && amount.isPositive ? amount.minor : null),
      transactionId: Value(d.transactionId),
      updatedAt: Value(DateTime.now()),
    );
  }

  /// Newest bill first. [query] matches the note and amount.
  Stream<List<ReceiptView>> watchAll({String query = ''}) {
    final r = _db.receipts;
    final q = _db.select(r).join(
      [
        leftOuterJoin(
          _db.transactions,
          _db.transactions.id.equalsExp(r.transactionId),
        ),
      ],
    )..orderBy([OrderingTerm.desc(r.issuedAt), OrderingTerm.desc(r.createdAt)]);
    final text = query.trim();
    if (text.isNotEmpty) {
      Expression<bool> match = r.note.lower().like('%${text.toLowerCase()}%');
      final amount = Money.tryParse(text);
      if (amount != null && amount.isPositive) {
        match |= text.contains('.')
            ? r.amount.equals(amount.minor)
            : r.amount.isBetweenValues(amount.minor, amount.minor + 99);
      }
      q.where(match);
    }
    return q.watch().map(
      (rows) => [
        for (final row in rows)
          (
            receipt: row.readTable(r),
            expense: row.readTableOrNull(_db.transactions),
          ),
      ],
    );
  }

  Stream<ReceiptView?> watchOne(String id) =>
      watchAll().map((all) => all.where((v) => v.receipt.id == id).firstOrNull);

  /// Receipts attached to one expense.
  Stream<List<Receipt>> watchForTransaction(String transactionId) =>
      (_db.select(_db.receipts)
            ..where((r) => r.transactionId.equals(transactionId))
            ..orderBy([(r) => OrderingTerm.asc(r.createdAt)]))
          .watch();

  /// Saves a picked photo as a new receipt.
  Future<String> add(String photoPath, ReceiptDraft d) async {
    final fileName = await _files.keep(photoPath);
    try {
      return (await _db
              .into(_db.receipts)
              .insertReturning(
                _companion(d).copyWith(fileName: Value(fileName)),
              ))
          .id;
    } on Object {
      await _files.remove(fileName); // don't leave an orphan photo
      rethrow;
    }
  }

  Future<void> update(String id, ReceiptDraft d) => (_db.update(
    _db.receipts,
  )..where((r) => r.id.equals(id))).write(_companion(d));

  /// Deletes the receipt and its photo. Only ever called after the user
  /// confirms; expenses are never touched.
  Future<void> delete(String id) async {
    final row = await (_db.select(
      _db.receipts,
    )..where((r) => r.id.equals(id))).getSingleOrNull();
    if (row == null) return;
    await (_db.delete(_db.receipts)..where((r) => r.id.equals(id))).go();
    await _files.remove(row.fileName);
  }

  /// Expenses around [around] to link a receipt to, nearest date first.
  Future<List<TransactionRecord>> linkableExpenses(DateTime around) async {
    final t = _db.transactions;
    final rows =
        await (_db.select(t)
              ..where(
                (t) =>
                    t.type.equalsValue(TransactionType.expense) &
                    t.occurredAt.isBetweenValues(
                      around.subtract(const Duration(days: 45)),
                      around.add(const Duration(days: 15)),
                    ),
              )
              ..limit(200))
            .get();
    int gap(TransactionRecord x) =>
        x.occurredAt.difference(around).inMinutes.abs();
    return rows..sort((a, b) => gap(a).compareTo(gap(b)));
  }
}

final receiptFilesProvider = Provider<ReceiptFiles>((ref) => ReceiptFiles());

final receiptsRepositoryProvider = Provider<ReceiptsRepository>(
  (ref) => ReceiptsRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(receiptFilesProvider),
  ),
);
