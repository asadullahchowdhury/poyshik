import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'app_database.steps.dart';
import 'seed.dart';
import 'tables.dart';

export 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Accounts,
    Categories,
    Transactions,
    Budgets,
    AppSettings,
    QuickTemplates,
    RecurringRules,
    BazarItems,
    Receipts,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Opens the on-device database, or [executor] in tests
  /// (e.g. `NativeDatabase.memory()`).
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'poyshik'));

  /// Schema changes, in order (see docs/DATABASE.md):
  /// 1. edit tables.dart and bump this number;
  /// 2. `dart run build_runner build` and `dart run drift_dev make-migrations`
  ///    (snapshots the schema, regenerates app_database.steps.dart and the
  ///    test helpers under test/drift/);
  /// 3. write the new `fromXToY` step in [migration] below;
  /// 4. extend test/drift/app/migration_test.dart and run the tests.
  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await seedDefaults(this);
    },
    // One generated step per version bump; it throws for any upgrade it
    // doesn't know, so a missing step fails loudly instead of corrupting data.
    onUpgrade: stepByStep(
      // v2: favourites, recurring rules, bazar list; transactions remember
      // the rule that created them. Rules first: the new column refers to it.
      from1To2: (m, schema) async {
        await m.createTable(schema.recurringRules);
        await m.createTable(schema.quickTemplates);
        await m.createTable(schema.bazarItems);
        await m.addColumn(schema.transactions, schema.transactions.recurringId);
      },
      // v3: a bought bazar item remembers the expense it was logged in.
      from2To3: (m, schema) async {
        await m.addColumn(schema.bazarItems, schema.bazarItems.transactionId);
      },
      // v4: receipts (photos of bills, with a note).
      from3To4: (m, schema) async {
        await m.createTable(schema.receipts);
        await m.createIndex(schema.idxReceiptsIssuedAt);
      },
    ),
    beforeOpen: (details) async {
      // SQLite leaves foreign keys off unless asked, per connection.
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
