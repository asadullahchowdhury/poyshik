import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../app/sheet.dart';
import '../../app/theme/theme.dart';
import '../../core/money/money.dart';
import '../../core/money/money_format.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/poyshik_card.dart';
import '../../core/widgets/section_header.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_localizations.dart';
import '../transactions/add_transaction_sheet.dart';
import '../transactions/transactions_repository.dart';
import '../voice/voice_sheet.dart';
import 'bazar_repository.dart';
import 'share_list_sheet.dart';

/// The shopping list: a notepad with tick boxes. Add, tick, untick, swipe
/// to delete; clear what's bought or untick all to reuse the list.
class BazarScreen extends ConsumerStatefulWidget {
  const BazarScreen({super.key});

  @override
  ConsumerState<BazarScreen> createState() => _BazarScreenState();
}

class _BazarScreenState extends ConsumerState<BazarScreen> {
  final _input = TextEditingController();
  final _focus = FocusNode();

  /// The order the user just dragged into, shown until the database
  /// catches up (so a dropped item never jumps back for a frame).
  List<String>? _dragOrder;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final text = _input.text;
    if (text.trim().isEmpty) return;
    _input.clear();
    unawaited(HapticFeedback.selectionClick());
    await ref.read(bazarRepositoryProvider).addFromText(text);
    _focus.requestFocus(); // a fresh line, ready for the next item
  }

  void _reorder(List<BazarItem> toBuy, int from, int to) {
    final ids = [for (final i in toBuy) i.id];
    final moved = ids.removeAt(from);
    ids.insert(to, moved); // [to] is already adjusted for the removal
    unawaited(HapticFeedback.selectionClick());
    setState(() => _dragOrder = ids);
    unawaited(ref.read(bazarRepositoryProvider).reorder(ids));
  }

  /// Say the whole list at once; each item lands on its own line.
  Future<void> _speak() async {
    final l10n = AppLocalizations.of(context);
    _focus.unfocus();
    final heard = await showVoiceSheet(context, hint: l10n.bazarVoiceHint);
    if (heard == null || heard.isEmpty || !mounted) return;
    final added = await ref
        .read(bazarRepositoryProvider)
        .addFromText(bestBazarText(heard));
    if (!mounted) return;
    unawaited(HapticFeedback.mediumImpact());
    _snack(added == 0 ? l10n.bazarNothingHeard : l10n.bazarAdded(added));
  }

  void _snack(String message, {VoidCallback? undo}) {
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        successSnackBar(
          context,
          message,
          action: undo == null
              ? null
              : SnackBarAction(label: l10n.txUndo, onPressed: undo),
        ),
      );
  }

  Future<void> _delete(BazarItem item) async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(bazarRepositoryProvider);
    final row = await repo.delete(item.id);
    if (row == null || !mounted) return;
    _snack(l10n.bazarItemDeleted, undo: () => unawaited(repo.restore(row)));
  }

  Future<void> _clearDone() async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(bazarRepositoryProvider);
    final rows = await repo.clearDone();
    if (rows.isEmpty || !mounted) return;
    _snack(
      l10n.bazarCleared(rows.length),
      undo: () => unawaited(repo.restoreAll(rows)),
    );
  }

  /// Opens the add sheet as a Groceries expense, pre-filled with what the
  /// ticked items cost (the user can still correct the total).
  /// Logs the bought items that aren't in an expense yet, then links them
  /// to the expense the user saves (nothing changes if they cancel).
  Future<void> _logSpend(List<BazarItem> bought) async {
    final l10n = AppLocalizations.of(context);
    final unlogged = bought.where((b) => b.transactionId == null).toList();
    if (unlogged.isEmpty) return;
    final estimate = unlogged.fold<int>(0, (sum, b) => sum + (b.estimate ?? 0));
    final categories = await ref
        .read(transactionsRepositoryProvider)
        .categoriesByUsage(CategoryKind.expense);
    if (!mounted) return;
    final groceries = categories
        .where((c) => c.systemKey == 'groceries')
        .firstOrNull;
    final saved = await showAddTransactionSheet(
      context,
      prefill: (
        type: TransactionType.expense,
        amount: estimate > 0 ? Money(estimate) : null,
        categoryId: groceries?.id,
        note: l10n.bazarExpenseNote,
      ),
    );
    if (saved == null) return;
    await ref.read(bazarRepositoryProvider).markLogged([
      for (final b in unlogged) b.id,
    ], saved);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final items = ref.watch(bazarItemsProvider).value ?? const [];
    var toBuy = items.where((i) => !i.isDone).toList();
    final drag = _dragOrder;
    if (drag != null) {
      final saved = [for (final i in toBuy) i.id];
      if (saved.join() == drag.join() || saved.length != drag.length) {
        _dragOrder = null; // the database has caught up (or items changed)
      } else {
        final at = {for (final (i, id) in drag.indexed) id: i};
        toBuy = [...toBuy]..sort((a, b) => (at[a.id] ?? 0) - (at[b.id] ?? 0));
      }
    }
    final bought = items.where((i) => i.isDone).toList();
    final estimate = toBuy.fold<int>(0, (s, i) => s + (i.estimate ?? 0));
    final paid = bought.fold<int>(0, (s, i) => s + (i.estimate ?? 0));
    // Logging only makes sense while something bought isn't logged yet.
    final hasUnlogged = bought.any((i) => i.transactionId == null);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.bazarTitle),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              tooltip: l10n.bazarShareTitle,
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: () => unawaited(showShareListSheet(context, items)),
            ),
          if (items.isNotEmpty)
            PopupMenuButton<String>(
              onSelected: (v) => unawaited(
                v == 'clear'
                    ? _clearDone()
                    : ref.read(bazarRepositoryProvider).untickAll(),
              ),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'clear',
                  enabled: bought.isNotEmpty,
                  child: Text(l10n.bazarClearDone),
                ),
                PopupMenuItem(
                  value: 'untick',
                  enabled: bought.isNotEmpty,
                  child: Text(l10n.bazarUntickAll),
                ),
              ],
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.screen,
          Space.sm,
          Space.screen,
          Space.huge,
        ),
        children: [
          if (items.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.xs,
                Space.sm,
                Space.xs,
                Space.lg,
              ),
              child: Text(
                l10n.bazarEmptyBody,
                style: AppType.body.copyWith(color: c.inkMuted),
              ),
            ),
          ] else
            SectionHeader(
              l10n.bazarToBuy(toBuy.length),
              trailing: estimate > 0
                  ? Text(
                      l10n.bazarEstimate(MoneyFormat.format(Money(estimate))),
                      style: AppType.caption.copyWith(color: c.inkMuted),
                    )
                  : null,
            ),
          // To buy, then the "Add an item" line at the bottom, like an
          // empty line on a page.
          PoyshikCard(
            padding: const EdgeInsets.symmetric(vertical: Space.xs),
            child: Column(
              children: [
                if (toBuy.isNotEmpty)
                  ReorderableListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    itemCount: toBuy.length,
                    onReorderItem: (from, to) => _reorder(toBuy, from, to),
                    proxyDecorator: (child, _, _) => Material(
                      color: c.surfaceRaised,
                      elevation: 6,
                      shadowColor: c.shadow,
                      borderRadius: BorderRadius.circular(Radii.md),
                      child: child,
                    ),
                    itemBuilder: (context, i) =>
                        ReorderableDelayedDragStartListener(
                          key: ValueKey(toBuy[i].id),
                          index: i,
                          child: _ItemTile(
                            item: toBuy[i],
                            divider: i > 0,
                            onDelete: (it) => unawaited(_delete(it)),
                            handle: ReorderableDragStartListener(
                              index: i,
                              child: Semantics(
                                label: l10n.bazarDragHint,
                                child: Padding(
                                  padding: const EdgeInsets.all(Space.sm),
                                  child: Icon(
                                    Icons.drag_indicator_rounded,
                                    size: 20,
                                    color: c.inkSubtle,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                  ),
                if (toBuy.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(left: 56),
                    child: Divider(),
                  ),
                _AddLine(
                  controller: _input,
                  focusNode: _focus,
                  onSubmit: () => unawaited(_add()),
                  onSpeak: () => unawaited(_speak()),
                ),
              ],
            ),
          ),
          if (bought.isNotEmpty) ...[
            const SizedBox(height: Space.xl),
            SectionHeader(
              paid > 0
                  ? '${l10n.bazarDone} · '
                        '${l10n.bazarPaid(MoneyFormat.format(Money(paid)))}'
                  : l10n.bazarDone,
              trailing: hasUnlogged
                  ? SectionAction(
                      label: l10n.bazarLogSpend,
                      onTap: () => unawaited(_logSpend(bought)),
                    )
                  : Text(
                      l10n.bazarAllLogged,
                      style: AppType.caption.copyWith(color: c.income),
                    ),
            ),
            PoyshikCard(
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              child: Column(
                children: [
                  for (var i = 0; i < bought.length; i++)
                    _ItemTile(
                      key: ValueKey(bought[i].id),
                      item: bought[i],
                      divider: i > 0,
                      onDelete: (it) => unawaited(_delete(it)),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The last line of the list: write the next item right where it goes.
/// Enter adds it and keeps the keyboard up for the one after; the mic takes
/// a whole spoken list.
class _AddLine extends StatelessWidget {
  const _AddLine({
    required this.controller,
    required this.focusNode,
    required this.onSubmit,
    required this.onSpeak,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onSubmit;
  final VoidCallback onSpeak;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.xs, 0),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.xs, 0, Space.md, 0),
            child: Icon(Icons.add_rounded, color: c.brand),
          ),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              // Keep the keyboard open: the next line is ready to write.
              onEditingComplete: () {},
              onSubmitted: (_) => onSubmit(),
              style: AppType.body.copyWith(color: c.ink),
              decoration: InputDecoration(
                hintText: l10n.bazarAddLine,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: Space.lg),
              ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: controller,
            builder: (context, value, _) => value.text.trim().isEmpty
                ? IconButton(
                    tooltip: l10n.voiceSpeak,
                    icon: Icon(Icons.mic_rounded, color: c.brand),
                    onPressed: onSpeak,
                  )
                : IconButton(
                    tooltip: l10n.bazarAddLine,
                    icon: Icon(Icons.keyboard_return_rounded, color: c.brand),
                    onPressed: onSubmit,
                  ),
          ),
        ],
      ),
    );
  }
}

/// One item: swipe to delete, tap to edit, tap the price spot to price it.
class _ItemTile extends ConsumerWidget {
  const _ItemTile({
    super.key,
    required this.item,
    required this.divider,
    required this.onDelete,
    this.handle,
  });

  final BazarItem item;
  final bool divider;
  final ValueChanged<BazarItem> onDelete;

  /// Drag handle (to-buy items only).
  final Widget? handle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final repo = ref.read(bazarRepositoryProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (divider)
          const Padding(padding: EdgeInsets.only(left: 56), child: Divider()),
        Dismissible(
          key: ValueKey('swipe-${item.id}'),
          direction: DismissDirection.endToStart,
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: Space.xl),
            color: c.expense.withValues(alpha: 0.12),
            child: Icon(Icons.delete_outline_rounded, color: c.expense),
          ),
          onDismissed: (_) => onDelete(item),
          child: _ItemRow(
            item: item,
            handle: handle,
            onToggle: () {
              unawaited(HapticFeedback.selectionClick());
              unawaited(repo.setDone(item.id, done: !item.isDone));
            },
            onEdit: () => unawaited(
              showAppSheet<void>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (_) => _EditItemSheet(item: item),
              ),
            ),
            onPrice: () => unawaited(
              showAppSheet<void>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (_) => _PriceSheet(item: item),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({
    required this.item,
    required this.onToggle,
    required this.onEdit,
    required this.onPrice,
    this.handle,
  });

  final BazarItem item;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final Widget? handle;

  /// The price spot: expected before buying (~৳), what was paid after.
  final VoidCallback onPrice;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final done = item.isDone;
    return InkWell(
      onTap: onEdit,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          Space.xs,
          Space.xxs,
          handle == null ? Space.lg : 0,
          0,
        ),
        child: Row(
          children: [
            Checkbox(
              value: done,
              onChanged: (_) => onToggle(),
              activeColor: c.brand,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            const SizedBox(width: Space.xs),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.md),
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: AppType.body.copyWith(
                    color: done ? c.inkSubtle : c.ink,
                    decoration: done ? TextDecoration.lineThrough : null,
                    decorationColor: c.inkSubtle,
                  ),
                  child: Text(item.name),
                ),
              ),
            ),
            if (item.transactionId != null) ...[
              Icon(Icons.check_circle_rounded, size: 14, color: c.income),
              const SizedBox(width: 3),
              Text(
                AppLocalizations.of(context).bazarLogged,
                style: AppType.caption.copyWith(color: c.income),
              ),
              const SizedBox(width: Space.sm),
            ],
            if (item.quantity != null)
              Text(
                item.quantity!,
                style: AppType.caption.copyWith(color: c.inkMuted),
              ),
            const SizedBox(width: Space.xs),
            // Its own tap target, so pricing never opens the edit sheet.
            InkWell(
              onTap: onPrice,
              borderRadius: BorderRadius.circular(Radii.sm),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                  child: Center(
                    widthFactor: 1,
                    child: item.estimate == null
                        ? Text(
                            '+${MoneyFormat.symbol}',
                            style: AppType.caption.copyWith(color: c.inkSubtle),
                          )
                        : Text(
                            done
                                ? MoneyFormat.format(Money(item.estimate!))
                                : '~${MoneyFormat.format(Money(item.estimate!))}',
                            style: done
                                ? AppType.label.copyWith(color: c.ink)
                                : AppType.caption.copyWith(color: c.inkMuted),
                          ),
                  ),
                ),
              ),
            ),
            ?handle,
          ],
        ),
      ),
    );
  }
}

class _EditItemSheet extends ConsumerStatefulWidget {
  const _EditItemSheet({required this.item});

  final BazarItem item;

  @override
  ConsumerState<_EditItemSheet> createState() => _EditItemSheetState();
}

class _EditItemSheetState extends ConsumerState<_EditItemSheet> {
  late final _name = TextEditingController(text: widget.item.name);
  late final _quantity = TextEditingController(text: widget.item.quantity);
  late final _price = TextEditingController(
    text: widget.item.estimate == null ? '' : '${widget.item.estimate! ~/ 100}',
  );

  @override
  void dispose() {
    _name.dispose();
    _quantity.dispose();
    _price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        Space.screen,
        Space.sm,
        Space.screen,
        Space.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.bazarEditTitle,
            style: AppType.titleMedium.copyWith(color: c.ink),
          ),
          const SizedBox(height: Space.lg),
          TextField(
            controller: _name,
            maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: l10n.bazarName,
              counterText: '',
            ),
          ),
          const SizedBox(height: Space.md),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _quantity,
                  maxLength: 30,
                  decoration: InputDecoration(
                    labelText: l10n.bazarQuantity,
                    counterText: '',
                  ),
                ),
              ),
              const SizedBox(width: Space.md),
              Expanded(
                child: TextField(
                  controller: _price,
                  keyboardType: TextInputType.number,
                  inputFormatters: _priceInput,
                  decoration: InputDecoration(
                    labelText: l10n.bazarPrice,
                    prefixText: '${MoneyFormat.symbol} ',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.lg),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () async {
                final name = _name.text.trim();
                if (name.isEmpty) return;
                final navigator = Navigator.of(context);
                final price = Money.tryParse(_price.text);
                await ref
                    .read(bazarRepositoryProvider)
                    .update(
                      widget.item.id,
                      name: name,
                      quantity: _quantity.text,
                      estimate: price,
                    );
                navigator.pop();
              },
              child: Text(l10n.commonSave),
            ),
          ),
        ],
      ),
    );
  }
}

/// Quick price entry for one item: expected before buying, paid after.
class _PriceSheet extends ConsumerStatefulWidget {
  const _PriceSheet({required this.item});

  final BazarItem item;

  @override
  ConsumerState<_PriceSheet> createState() => _PriceSheetState();
}

class _PriceSheetState extends ConsumerState<_PriceSheet> {
  late final _price = TextEditingController(
    text: widget.item.estimate == null ? '' : '${widget.item.estimate! ~/ 100}',
  );

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  Future<void> _save(Money? price) async {
    final navigator = Navigator.of(context);
    await ref.read(bazarRepositoryProvider).setPrice(widget.item.id, price);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final item = widget.item;
    Money? parsed() => Money.tryParse(_price.text);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        Space.screen,
        Space.sm,
        Space.screen,
        Space.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.bazarPriceTitle(item.name),
            style: AppType.titleMedium.copyWith(color: c.ink),
          ),
          const SizedBox(height: Space.xs),
          Text(
            item.isDone ? l10n.bazarPriceHelpBought : l10n.bazarPriceHelpToBuy,
            style: AppType.caption.copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: Space.lg),
          TextField(
            controller: _price,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: _priceInput,
            style: AppType.amountMedium.copyWith(color: c.ink),
            decoration: InputDecoration(
              prefixText: '${MoneyFormat.symbol} ',
              hintText: '0',
            ),
            onSubmitted: (_) => unawaited(_save(parsed())),
          ),
          const SizedBox(height: Space.lg),
          Row(
            children: [
              if (item.estimate != null)
                TextButton(
                  onPressed: () => unawaited(_save(null)),
                  child: Text(l10n.bazarPriceClear),
                ),
              const Spacer(),
              FilledButton(
                onPressed: () => unawaited(_save(parsed())),
                // The theme's full-width minimum can't be laid out in a Row.
                style: FilledButton.styleFrom(minimumSize: const Size(96, 52)),
                child: Text(l10n.commonSave),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Home card: what's left to buy. Shown only while the list has items to buy.
class BazarHomeCard extends ConsumerWidget {
  const BazarHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final toBuy = (ref.watch(bazarItemsProvider).value ?? const [])
        .where((i) => !i.isDone)
        .toList();
    final preview = toBuy.take(3).map((i) => i.name).join(' · ');
    final more = toBuy.length - 3;
    return PoyshikCard(
      onTap: () => context.go(Routes.bazar),
      padding: const EdgeInsets.all(Space.lg),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(Radii.md),
            ),
            child: Icon(Icons.shopping_basket_rounded, color: c.accent),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${l10n.bazarTitle} · ${l10n.bazarToBuy(toBuy.length)}',
                  style: AppType.bodyStrong.copyWith(color: c.ink),
                ),
                Text(
                  more > 0 ? '$preview  ${l10n.homeBazarMore(more)}' : preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.caption.copyWith(color: c.inkMuted),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: c.inkSubtle),
        ],
      ),
    );
  }
}

/// Whether Home shows the bazar card.
final hasBazarToBuyProvider = Provider<bool>(
  (ref) =>
      (ref.watch(bazarItemsProvider).value ?? const []).any((i) => !i.isDone),
);

/// Whole-number prices, typed in English or Bangla digits.
final _priceInput = [
  FilteringTextInputFormatter.allow(RegExp('[0-9০-৯]')),
  LengthLimitingTextInputFormatter(9),
];
