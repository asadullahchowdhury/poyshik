import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:poyshik/app/sheet.dart';

/// Sheets keep their Save button clear of Android's navigation bar:
/// the full button bar, only the thin gesture strip, nothing extra while
/// the keyboard is up.
void main() {
  const height = 800.0;

  Future<double> saveBottomGap(
    WidgetTester tester, {
    required double navBar,
    double keyboard = 0,
  }) async {
    tester.view.physicalSize = const Size(400, height);
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = FakeViewPadding(bottom: navBar);
    // Android reports the bar as padding only where the keyboard isn't.
    tester.view.padding = FakeViewPadding(
      bottom: (navBar - keyboard).clamp(0, navBar),
    );
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAppSheet<void>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (context) => Padding(
                  // What the app's sheets do for the keyboard.
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom,
                  ),
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(height: 200),
                      FilledButton(onPressed: null, child: Text('Save')),
                    ],
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final save = tester.getRect(find.widgetWithText(FilledButton, 'Save'));
    return height - save.bottom;
  }

  testWidgets('three-button bar: Save sits above it', (tester) async {
    expect(await saveBottomGap(tester, navBar: 48), greaterThanOrEqualTo(48));
  });

  testWidgets('gesture bar: only the thin strip is added', (tester) async {
    final gap = await saveBottomGap(tester, navBar: 20);
    expect(gap, greaterThanOrEqualTo(20));
    expect(gap, lessThan(48));
  });

  testWidgets('keyboard open: no extra space under it', (tester) async {
    final gap = await saveBottomGap(tester, navBar: 48, keyboard: 300);
    expect(gap, greaterThanOrEqualTo(300));
    expect(gap, lessThan(300 + 8));
  });
}
