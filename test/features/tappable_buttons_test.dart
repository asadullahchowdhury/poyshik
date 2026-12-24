import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:poyshik/app/theme/theme.dart';
import 'package:poyshik/data/db/app_database.dart';
import 'package:poyshik/data/db/database_provider.dart';
import 'package:poyshik/features/bazar/bazar_repository.dart';
import 'package:poyshik/features/bazar/bazar_screen.dart';
import 'package:poyshik/features/recurring/recurring_ui.dart';
import 'package:poyshik/features/transactions/add_transaction_sheet.dart';
import 'package:poyshik/l10n/app_localizations.dart';

/// Real screens with the real theme: buttons must be laid out, visible and
/// do their job. (The theme's full-width buttons once vanished inside Rows.)
void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> show(
    WidgetTester tester,
    Widget home, {
    Size size = const Size(1080, 2400),
    double ratio = 2.625,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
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
          home: home,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await db.close();
  }

  Widget opener() => Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () => showAddTransactionSheet(context),
        child: const Text('open'),
      ),
    ),
  );

  Future<void> addDueBill(WidgetTester tester) => tester.runAsync(() async {
    final cash = await db.select(db.accounts).getSingle();
    final food = await (db.select(
      db.categories,
    )..where((c) => c.systemKey.equals('food'))).getSingle();
    final now = DateTime.now();
    await db
        .into(db.recurringRules)
        .insert(
          RecurringRulesCompanion.insert(
            type: TransactionType.expense,
            amount: 90000,
            accountId: cash.id,
            categoryId: Value(food.id),
            frequency: RecurrenceFrequency.monthly,
            startDate: now,
            nextDue: now,
            autoLog: const Value(false),
          ),
        );
  });

  for (final (label, entries) in [('Paid', 1), ('Skip', 0)]) {
    testWidgets('a due bill on Home can be answered with $label', (
      tester,
    ) async {
      await addDueBill(tester);
      await show(
        tester,
        const Scaffold(body: SingleChildScrollView(child: UpcomingSection())),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(label));
      await settle(tester);

      final logged = await tester.runAsync(
        () => db.select(db.transactions).get(),
      );
      final rule = await tester.runAsync(
        () => db.select(db.recurringRules).getSingle(),
      );
      expect(logged, hasLength(entries));
      expect(rule!.nextDue.isAfter(DateTime.now()), isTrue);
      await close(tester);
    });
  }

  testWidgets('a bazar price saves with its button, in Bangla digits too', (
    tester,
  ) async {
    await tester.runAsync(() => BazarRepository(db).addFromText('Rice'));
    await show(tester, const BazarScreen());
    await tester.tap(find.text('+৳'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(TextField).last, '৫০০');
    await tester.tap(find.text('Save'));
    await settle(tester);

    final item = await tester.runAsync(
      () => db.select(db.bazarItems).getSingle(),
    );
    expect(item!.estimate, 50000);
    await close(tester);
  });

  testWidgets('Undo also removes the repeat and favourite it created', (
    tester,
  ) async {
    await show(tester, opener());
    await tester.tap(find.text('open'));
    await settle(tester);
    await tester.tap(find.text('5'));
    await tester.tap(find.text('Food'));
    await settle(tester);

    await tester.ensureVisible(find.text('Repeat'));
    await tester.tap(find.text('Repeat'));
    await settle(tester);
    await tester.tap(find.text('Every month'));
    await settle(tester);
    await tester.tap(find.byType(FilledButton).last);
    await settle(tester);
    final star = find.byIcon(Icons.star_outline_rounded);
    await tester.ensureVisible(star);
    await tester.tap(star);
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);

    Future<List<int>> counts() async => (await tester.runAsync(
      () async => [
        (await db.select(db.transactions).get()).length,
        (await db.select(db.recurringRules).get()).length,
        (await db.select(db.quickTemplates).get()).length,
      ],
    ))!;
    expect(await counts(), [1, 1, 1]);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(await counts(), [0, 0, 0]);
    await close(tester);
  });

  testWidgets('All and Save are in sight on a small phone', (tester) async {
    await show(tester, opener(), size: const Size(720, 1280), ratio: 2);
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.text('All').hitTestable(), findsOneWidget);
    expect(find.text('Save').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Picking one that was off-screen scrolls it into view.
    await tester.tap(find.text('All'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, 'gift');
    await settle(tester);
    await tester.tap(find.text('Gifts & giving').last);
    await settle(tester);
    expect(find.text('Gifts & giving').hitTestable(), findsOneWidget);
    await close(tester);
  });

  test('system bars match the theme', () {
    final bars = systemBars(Brightness.light, PoyshikColors.light);
    expect(bars.statusBarColor, Colors.transparent);
    expect(bars.systemNavigationBarColor, PoyshikColors.light.surface);
    expect(bars, isA<SystemUiOverlayStyle>());
  });
}
