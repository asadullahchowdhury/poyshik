import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:poyshik/app/theme/theme.dart';
import 'package:poyshik/core/money/money.dart';
import 'package:poyshik/data/db/app_database.dart';
import 'package:poyshik/data/db/database_provider.dart';
import 'package:poyshik/data/settings_repository.dart';
import 'package:poyshik/features/categories/all_categories_sheet.dart';
import 'package:poyshik/features/categories/category_screen.dart';
import 'package:poyshik/features/transactions/transactions_repository.dart';
import 'package:poyshik/l10n/app_localizations.dart';

void main() {
  testWidgets('a category page shows its month, trend and entries', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final now = DateTime.now();
    final thisMonth = DateTime(now.year, now.month);
    final lastMonth = DateTime(now.year, now.month - 1);
    late String food;
    await tester.runAsync(() async {
      final repo = TransactionsRepository(db, SettingsRepository(db));
      final cash = (await db.select(db.accounts).getSingle()).id;
      food = (await (db.select(
        db.categories,
      )..where((c) => c.systemKey.equals('food'))).getSingle()).id;
      Future<void> spend(int taka, DateTime at, String note) => repo.add((
        type: TransactionType.expense,
        amount: Money.taka(taka),
        accountId: cash,
        categoryId: food,
        toAccountId: null,
        occurredAt: at,
        note: note,
      ));
      await spend(300, thisMonth.add(const Duration(hours: 9)), 'Biryani');
      await spend(200, thisMonth.add(const Duration(hours: 13)), 'Tea');
      await spend(250, lastMonth.add(const Duration(days: 4)), 'Pizza');
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: CategoryScreen(categoryId: food),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await settle();

    // This month: 500 spent, up 100% on last month's 250, two entries.
    final month = DateFormat('MMMM y').format(thisMonth);
    expect(find.text('Food'), findsWidgets);
    expect(find.text('Spent in $month'), findsOneWidget);
    expect(find.text('100% more than last month.'), findsOneWidget);
    expect(find.textContaining('Biryani'), findsOneWidget);
    expect(find.textContaining('Tea'), findsOneWidget);
    expect(find.textContaining('Pizza'), findsNothing);
    expect(find.text('Set a monthly limit'), findsOneWidget);

    // Tapping last month's bar switches to it.
    await tester.tap(find.text(DateFormat('MMM').format(lastMonth)));
    await settle();
    expect(
      find.text('Spent in ${DateFormat('MMMM y').format(lastMonth)}'),
      findsOneWidget,
    );
    expect(find.textContaining('Pizza'), findsOneWidget);
    expect(find.textContaining('Biryani'), findsNothing);

    // Editing is the pencil.
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await settle();
    expect(find.text('Edit category'), findsOneWidget);

    // Unmount first so the page's database watchers stop, let drift's
    // zero-delay cleanup timers run, then close.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await db.close();
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('All sheet searches, hides with a switch, and picks', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    String? picked;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => picked = await showAllCategoriesSheet(
                  context,
                  kind: CategoryKind.expense,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await tester.tap(find.text('open'));
    await settle();
    expect(find.text('Food'), findsOneWidget);
    expect(find.text('Rent'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 're');
    await settle();
    expect(find.text('Rent'), findsOneWidget);
    expect(find.text('Food'), findsNothing);

    // Hide Rent: it moves under "Hidden from quick entry".
    await tester.tap(find.byType(Switch).first);
    await settle();
    expect(find.text('HIDDEN FROM QUICK ENTRY'), findsOneWidget);
    final rent = await tester.runAsync(
      () => (db.select(
        db.categories,
      )..where((c) => c.systemKey.equals('rent'))).getSingle(),
    );
    expect(rent!.isArchived, isTrue);

    // A shown one is picked with a tap.
    await tester.enterText(find.byType(TextField), 'groc');
    await settle();
    await tester.tap(find.text('Groceries'));
    await settle();
    final groceries = await tester.runAsync(
      () => (db.select(
        db.categories,
      )..where((c) => c.systemKey.equals('groceries'))).getSingle(),
    );
    expect(picked, groceries!.id);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await db.close();
  }, timeout: const Timeout(Duration(minutes: 1)));
}
