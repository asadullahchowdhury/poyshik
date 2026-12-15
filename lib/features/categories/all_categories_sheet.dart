import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/sheet.dart';
import '../../app/theme/theme.dart';
import '../../core/widgets/app_icons.dart';
import '../../core/widgets/category_icon.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_localizations.dart';
import 'categories_repository.dart';
import 'category_label.dart';

/// Every category of [kind] with a search box: tap a shown one to pick it,
/// or flip a switch to show or hide one in quick entry. Returns the picked
/// category's id, or null.
Future<String?> showAllCategoriesSheet(
  BuildContext context, {
  required CategoryKind kind,
  String? selectedId,
}) => showAppSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => AllCategoriesSheet(kind: kind, selectedId: selectedId),
);

class AllCategoriesSheet extends ConsumerStatefulWidget {
  const AllCategoriesSheet({super.key, required this.kind, this.selectedId});

  final CategoryKind kind;
  final String? selectedId;

  @override
  ConsumerState<AllCategoriesSheet> createState() => _AllCategoriesSheetState();
}

class _AllCategoriesSheetState extends ConsumerState<AllCategoriesSheet> {
  String _query = '';

  bool _matches(Category cat, AppLocalizations l10n) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return cat.label(l10n).toLowerCase().contains(q) ||
        cat.name.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    List<Category> list(bool archived) =>
        (ref
                    .watch(
                      categoryListProvider((
                        kind: widget.kind,
                        archived: archived,
                      )),
                    )
                    .value ??
                const <Category>[])
            .where((cat) => _matches(cat, l10n))
            .toList();
    final shown = list(false);
    final hidden = list(true);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.screen,
                0,
                Space.screen,
                Space.sm,
              ),
              child: TextField(
                decoration: InputDecoration(
                  hintText: l10n.categorySearchHint,
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(
                  Space.screen,
                  0,
                  Space.screen,
                  Space.xxl,
                ),
                children: [
                  if (shown.isEmpty && hidden.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.xl),
                      child: Center(
                        child: Text(
                          l10n.categoryNoMatch,
                          style: AppType.body.copyWith(color: c.inkMuted),
                        ),
                      ),
                    ),
                  for (final cat in shown)
                    _Row(
                      category: cat,
                      selected: cat.id == widget.selectedId,
                      onTap: () => Navigator.of(context).pop(cat.id),
                    ),
                  if (hidden.isNotEmpty) ...[
                    const SizedBox(height: Space.lg),
                    Text(
                      l10n.categoriesHidden.toUpperCase(),
                      style: AppType.overline.copyWith(color: c.inkMuted),
                    ),
                    const SizedBox(height: Space.xs),
                    Text(
                      l10n.categoriesHiddenHint,
                      style: AppType.caption.copyWith(color: c.inkMuted),
                    ),
                    const SizedBox(height: Space.sm),
                    // A hidden one is turned on with its switch first, so
                    // picking never changes the list by surprise.
                    for (final cat in hidden)
                      _Row(category: cat, selected: false, onTap: null),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends ConsumerWidget {
  const _Row({
    required this.category,
    required this.selected,
    required this.onTap,
  });

  final Category category;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final hidden = category.isArchived;
    return InkWell(
      borderRadius: BorderRadius.circular(Radii.md),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Row(
          children: [
            Opacity(
              opacity: hidden ? 0.5 : 1,
              child: CategoryIcon(
                icon: AppIcons.of(category.icon),
                color: PoyshikColors.categoryPalette[category.colorIndex],
                size: 40,
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Text(
                category.label(AppLocalizations.of(context)),
                style: AppType.bodyStrong.copyWith(
                  color: hidden ? c.inkMuted : c.ink,
                ),
              ),
            ),
            if (selected) Icon(Icons.check_rounded, color: c.brand),
            if (!category.isOther || hidden)
              Switch(
                value: !hidden,
                onChanged: (show) => unawaited(
                  ref
                      .read(categoriesRepositoryProvider)
                      .setArchived(category.id, archived: !show),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
