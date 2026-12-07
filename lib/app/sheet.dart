import 'package:material_ui/material_ui.dart';

/// The app's bottom sheet: [showModalBottomSheet] whose content always
/// stays clear of Android's navigation bar.
///
/// Apps are drawn edge to edge (Android 15+), and Flutter's sheets leave
/// the bottom edge to the content, even with `useSafeArea`. On phones with
/// the three-button bar, that bar covered the bottom of every sheet, Save
/// buttons included. The bottom [SafeArea] reserves exactly what the phone
/// reports: the button bar's height, or just the thin strip of the gesture
/// handle on gesture phones. It adds nothing while the keyboard is open,
/// since sheets already lift themselves above the keyboard.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useSafeArea = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    builder: (sheetContext) => SafeArea(
      top: false,
      left: false,
      right: false,
      child: builder(sheetContext),
    ),
  );
}
