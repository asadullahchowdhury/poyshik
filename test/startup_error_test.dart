import 'package:flutter_test/flutter_test.dart';
import 'package:poyshik/app/startup_error.dart';

void main() {
  testWidgets('newer data: explains, reassures, never a blank screen', (
    tester,
  ) async {
    await tester.pumpWidget(
      const StartupErrorApp(
        newerData: true,
        detail: 'Bad state: asked to downgrade from versions 3 to 2',
      ),
    );
    expect(find.text('Your data is from a newer Poyshik'), findsOneWidget);
    expect(find.textContaining('Nothing has been changed'), findsOneWidget);
    expect(find.textContaining('poyshik.vercel.app'), findsWidgets);
    expect(find.text('Copy download link'), findsOneWidget);
  });

  testWidgets('other failures get the general message', (tester) async {
    await tester.pumpWidget(const StartupErrorApp(newerData: false));
    expect(find.text("Poyshik couldn't open your data"), findsOneWidget);
  });
}
