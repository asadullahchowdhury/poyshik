import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme/theme.dart';

/// Shown instead of a blank screen when the data can't be opened, most
/// often because a newer Poyshik upgraded it and an older one was installed
/// back over it. Nothing is changed or deleted; installing the latest
/// version opens it again. Plain English and Bangla, since settings (and
/// the chosen language) live in the database that couldn't be read.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key, required this.newerData, this.detail});

  /// True when the data was saved by a newer version of Poyshik.
  final bool newerData;
  final String? detail;

  static const _site = 'poyshik.vercel.app';

  @override
  Widget build(BuildContext context) {
    final title = newerData
        ? 'Your data is from a newer Poyshik'
        : "Poyshik couldn't open your data";
    final body = newerData
        ? 'This version is older than the one that last saved your data, so it '
              "can't read it. Nothing has been changed or deleted.\n\n"
              'Install the latest Poyshik from $_site and everything will be '
              'back as it was. Please don\'t clear the app\'s data or uninstall it.'
        : 'Nothing has been deleted. Try opening Poyshik again. If this keeps '
              'happening, install the latest version from $_site. Please '
              "don't clear the app's data or uninstall it.";
    const bangla =
        'আপনার তথ্য নিরাপদ আছে, কিছুই মুছে যায়নি। poyshik.vercel.app থেকে '
        'সর্বশেষ পয়শিক ইনস্টল করুন। অ্যাপের ডেটা মুছবেন না বা আনইনস্টল করবেন না।';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      home: Builder(
        builder: (context) {
          final c = context.colors;
          return Scaffold(
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(Space.screen),
                children: [
                  const SizedBox(height: Space.huge),
                  Icon(Icons.shield_outlined, size: 48, color: c.brand),
                  const SizedBox(height: Space.xl),
                  Text(title, style: AppType.titleLarge.copyWith(color: c.ink)),
                  const SizedBox(height: Space.md),
                  Text(
                    body,
                    style: AppType.body.copyWith(
                      color: c.inkMuted,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: Space.lg),
                  Text(
                    bangla,
                    style: AppType.body.copyWith(
                      color: c.inkMuted,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: Space.xl),
                  OutlinedButton.icon(
                    onPressed: () => Clipboard.setData(
                      const ClipboardData(text: 'https://$_site'),
                    ),
                    icon: const Icon(Icons.copy_rounded),
                    label: const Text('Copy download link'),
                  ),
                  if (detail != null) ...[
                    const SizedBox(height: Space.xxl),
                    Text(
                      detail!,
                      style: AppType.caption.copyWith(color: c.inkSubtle),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
