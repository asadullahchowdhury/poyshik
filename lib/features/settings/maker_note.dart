import 'package:material_ui/material_ui.dart';

import '../../app/theme/theme.dart';
import '../../core/widgets/motion.dart';
import '../../l10n/app_localizations.dart';

/// Settings → About: a short note from the maker and his brush signature,
/// which writes itself on once (like the website footer). Tinted with the
/// brand colour so it reads in light and dark mode.
class MakerNote extends StatelessWidget {
  const MakerNote({super.key});

  /// What screen readers say for the signature.
  static const makerName = 'Rahat Chowdhury';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final reduced = Motion.reduced(context);

    final signature = Semantics(
      label: makerName,
      image: true,
      child: ExcludeSemantics(
        child: ColorFiltered(
          colorFilter: ColorFilter.mode(c.brand, BlendMode.srcIn),
          child: Image.asset(
            'assets/brand/rahat-signature.webp',
            height: 64,
            fit: BoxFit.contain,
            alignment: Alignment.centerLeft,
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.makerNote,
          style: AppType.body.copyWith(color: c.inkMuted, height: 1.5),
        ),
        const SizedBox(height: Space.lg),
        Text(
          l10n.makerCredit.toUpperCase(),
          style: AppType.overline.copyWith(color: c.inkSubtle),
        ),
        const SizedBox(height: Space.xs),
        Transform.rotate(
          angle: -0.06, // a slight sign-off tilt
          alignment: Alignment.centerLeft,
          child: reduced
              ? signature
              : TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 1500),
                  curve: Curves.easeInOut,
                  // Ink revealed left to right, as if being written.
                  builder: (context, t, child) => ClipRect(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: t,
                      child: child,
                    ),
                  ),
                  child: signature,
                ),
        ),
      ],
    );
  }
}
