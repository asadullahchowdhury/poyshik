import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/sheet.dart';
import '../../app/theme/theme.dart';
import '../../core/money/money_format.dart';
import '../../core/widgets/feedback.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_localizations.dart';
import 'bazar_repository.dart';

/// Send the list to someone: a preview of the text, two switches, and
/// Copy / Share (WhatsApp, Messenger, SMS… through Android's share menu).
Future<void> showShareListSheet(BuildContext context, List<BazarItem> items) =>
    showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ShareListSheet(items: items),
    );

class _ShareListSheet extends StatefulWidget {
  const _ShareListSheet({required this.items});

  final List<BazarItem> items;

  @override
  State<_ShareListSheet> createState() => _ShareListSheetState();
}

class _ShareListSheetState extends State<_ShareListSheet> {
  // Usually only what's left to buy, without your expected prices.
  bool _prices = false;
  bool _bought = false;

  String _text(AppLocalizations l10n) => formatBazarList(
    widget.items,
    title: l10n.bazarTitle,
    boughtLabel: l10n.bazarBoughtLabel,
    money: MoneyFormat.format,
    includeBought: _bought,
    includePrices: _prices,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final text = _text(l10n);
    final hasBought = widget.items.any((i) => i.isDone);
    final hasPrices = widget.items.any((i) => i.estimate != null);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.screen,
        Space.sm,
        Space.screen,
        Space.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.bazarShareTitle,
            style: AppType.titleMedium.copyWith(color: c.ink),
          ),
          const SizedBox(height: Space.md),
          // What the other person will receive.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.35,
            ),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(Space.lg),
              decoration: BoxDecoration(
                color: c.surfaceRaised,
                borderRadius: BorderRadius.circular(Radii.md),
              ),
              child: SingleChildScrollView(
                child: Text(
                  text,
                  style: AppType.body.copyWith(color: c.ink, height: 1.6),
                ),
              ),
            ),
          ),
          const SizedBox(height: Space.sm),
          if (hasPrices)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.bazarShareWithPrices),
              value: _prices,
              onChanged: (v) => setState(() => _prices = v),
            ),
          if (hasBought)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.bazarShareWithBought),
              value: _bought,
              onChanged: (v) => setState(() => _bought = v),
            ),
          const SizedBox(height: Space.md),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded),
                  label: Text(l10n.bazarCopy),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final navigator = Navigator.of(context);
                    final snack = successSnackBar(context, l10n.bazarCopied);
                    await Clipboard.setData(ClipboardData(text: text));
                    unawaited(HapticFeedback.selectionClick());
                    navigator.pop();
                    messenger
                      ..hideCurrentSnackBar()
                      ..showSnackBar(snack);
                  },
                ),
              ),
              const SizedBox(width: Space.md),
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.share_rounded),
                  label: Text(l10n.bazarShare),
                  onPressed: () async {
                    final navigator = Navigator.of(context);
                    await SharePlus.instance.share(ShareParams(text: text));
                    navigator.pop();
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
