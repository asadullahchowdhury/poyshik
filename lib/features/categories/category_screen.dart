import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/router.dart';
import '../../app/theme/theme.dart';
import '../../core/dates/periods.dart';
import '../../core/money/money.dart';
import '../../core/money/money_format.dart';
import '../../core/widgets/amount_text.dart';
import '../../core/widgets/app_icons.dart';
import '../../core/widgets/category_icon.dart';
import '../../core/widgets/poyshik_card.dart';
import '../../data/db/app_database.dart';
import '../../l10n/app_localizations.dart';
import '../budgets/budget_repository.dart';
import '../budgets/budget_sheet.dart';
import '../home/summary_repository.dart';
import '../transactions/activity_screen.dart';
import '../transactions/day_groups.dart';
import '../transactions/transactions_repository.dart';
import 'categories_repository.dart';
import 'category_form_sheet.dart';
import 'category_label.dart';

/// Opens one category's page, on the month containing [month] (today if
/// null).
Future<void> openCategory(
  BuildContext context,
  String categoryId, {
  DateTime? month,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => CategoryScreen(categoryId: categoryId, month: month),
  ),
);

/// Most entries a month shows here; beyond that, Activity has them all.
const _pageLimit = 200;

/// One category: a month's total against last month, its limit, a
/// 6-month trend (tap a bar to switch month) and that month's entries.
class CategoryScreen extends ConsumerStatefulWidget {
  const CategoryScreen({super.key, required this.categoryId, this.month});

  final String categoryId;
  final DateTime? month;

  @override
  ConsumerState<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends ConsumerState<CategoryScreen> {
  late DateTime _month = _firstOfMonth(widget.month ?? DateTime.now());

  static DateTime _firstOfMonth(DateTime t) => DateTime(t.year, t.month);

  bool get _isCurrentMonth => _month == _firstOfMonth(DateTime.now());

  void _shift(int months) =>
      setState(() => _month = DateTime(_month.year, _month.month + months));

  void _showInActivity() {
    ref.read(activityFilterProvider.notifier).set((
      query: '',
      type: null,
      accountId: null,
      categoryId: widget.categoryId,
      range: null,
    ));
    // Close this page first, so it isn't left on top of the tab we came
    // from, then switch to Activity with the category filter on.
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.go(Routes.activity);
  }

  Future<void> _edit(Category category) async {
    final deleted = await showCategoryFormSheet(
      context,
      kind: category.kind,
      category: category,
    );
    if (deleted && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final category = ref.watch(categoryProvider(widget.categoryId)).value;
    if (category == null) return Scaffold(appBar: AppBar());
    final isExpense = category.kind == CategoryKind.expense;
    final color = PoyshikColors.categoryPalette[category.colorIndex];

    // Six months ending with the one shown, bucketed by local month.
    final first = DateTime(_month.year, _month.month - 5);
    final entries =
        ref
            .watch(
              categoryEntriesProvider((
                categoryId: category.id,
                range: DateRange(
                  first,
                  DateTime(_month.year, _month.month + 1),
                ),
              )),
            )
            .value ??
        const [];
    final months = [
      for (var i = 0; i < 6; i++) DateTime(first.year, first.month + i),
    ];
    final totals = {for (final m in months) m: Money.zero};
    for (final (at, amount) in entries) {
      final m = _firstOfMonth(at);
      totals[m] = (totals[m] ?? Money.zero) + amount;
    }
    final total = totals[_month]!;
    final previous = totals[DateTime(_month.year, _month.month - 1)]!;

    final views = ref
        .watch(
          _monthViewsProvider((
            categoryId: category.id,
            range: monthRange(_month),
          )),
        )
        .value;
    final limits = ref.watch(categoryLimitsProvider).value;
    final limit = isExpense ? (limits?[category.id]) : null;
    final monthName = DateFormat('MMMM y').format(_month);
    final foldsHidden =
        category.isOther &&
        !category.isArchived &&
        (ref
                    .watch(
                      categoryListProvider((
                        kind: category.kind,
                        archived: true,
                      )),
                    )
                    .value ??
                const [])
            .isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(category.label(l10n)),
        actions: [
          IconButton(
            tooltip: l10n.categoryEdit,
            icon: const Icon(Icons.edit_rounded),
            onPressed: () => unawaited(_edit(category)),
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
          PoyshikCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CategoryIcon(
                      icon: AppIcons.of(category.icon),
                      color: color,
                      size: 40,
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.chevron_left_rounded),
                      onPressed: () => _shift(-1),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right_rounded),
                      onPressed: _isCurrentMonth ? null : () => _shift(1),
                    ),
                  ],
                ),
                const SizedBox(height: Space.md),
                Text(
                  isExpense
                      ? l10n.categoryPageSpent(monthName)
                      : l10n.categoryPageEarned(monthName),
                  style: AppType.caption.copyWith(color: c.inkMuted),
                ),
                const SizedBox(height: Space.xs),
                AmountText(total, size: AmountSize.large),
                if (_change(l10n, total, previous) case final text?) ...[
                  const SizedBox(height: Space.xs),
                  Text(
                    text,
                    style: AppType.caption.copyWith(color: c.inkMuted),
                  ),
                ],
                if (foldsHidden) ...[
                  const SizedBox(height: Space.xs),
                  Text(
                    l10n.categoryOtherNote,
                    style: AppType.caption.copyWith(color: c.inkMuted),
                  ),
                ],
                if (isExpense) ...[
                  const SizedBox(height: Space.lg),
                  _LimitBar(
                    category: category,
                    limit: limit,
                    spent: total,
                    color: color,
                  ),
                ],
              ],
            ),
          ),
          // Other can't be hidden (hidden categories count under it), but
          // one hidden before this rule existed can be shown again.
          if (!category.isOther || category.isArchived) ...[
            const SizedBox(height: Space.md),
            PoyshikCard(child: CategoryVisibilityRow(category: category)),
          ],
          const SizedBox(height: Space.md),
          PoyshikCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.categoryPageLastMonths.toUpperCase(),
                  style: AppType.overline.copyWith(color: c.inkMuted),
                ),
                const SizedBox(height: Space.lg),
                _MonthBars(
                  months: months,
                  totals: totals,
                  selected: _month,
                  color: color,
                  onTap: (m) => setState(() => _month = m),
                ),
              ],
            ),
          ),
          if (views != null && views.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.xl),
              child: Center(
                child: Text(
                  l10n.categoryPageNoEntries(monthName),
                  style: AppType.body.copyWith(color: c.inkMuted),
                ),
              ),
            ),
          for (final group in groupByDay(views ?? const []))
            DaySection(group: group),
          const SizedBox(height: Space.lg),
          Center(
            child: TextButton.icon(
              onPressed: _showInActivity,
              icon: const Icon(Icons.receipt_long_rounded, size: 18),
              label: Text(l10n.categoryPageAllInActivity),
            ),
          ),
        ],
      ),
    );
  }

  String? _change(AppLocalizations l10n, Money now, Money before) {
    if (!now.isPositive && !before.isPositive) return null;
    final pct = percentChange(now, before);
    if (pct == null) return null;
    if (pct == 0) return l10n.categoryPageSame;
    return l10n.insightChange(pct.abs(), pct > 0 ? 'more' : 'less', 'month');
  }
}

final _monthViewsProvider =
    StreamProvider.family<
      List<TransactionView>,
      ({String categoryId, DateRange range})
    >(
      (ref, q) => ref
          .watch(transactionsRepositoryProvider)
          .watchViews(
            filter: (
              query: '',
              type: null,
              accountId: null,
              categoryId: q.categoryId,
              range: q.range,
            ),
            limit: _pageLimit,
          ),
    );

/// "Show in quick entry" switch, with what hiding means when it's off.
class CategoryVisibilityRow extends ConsumerWidget {
  const CategoryVisibilityRow({super.key, required this.category});

  final Category category;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.categoryShowInEntry,
                style: AppType.bodyStrong.copyWith(color: c.ink),
              ),
              if (category.isArchived) ...[
                const SizedBox(height: Space.xs),
                Text(
                  l10n.categoryHiddenNote,
                  style: AppType.caption.copyWith(color: c.inkMuted),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: Space.md),
        Switch(
          value: !category.isArchived,
          onChanged: (show) => unawaited(
            ref
                .read(categoriesRepositoryProvider)
                .setArchived(category.id, archived: !show),
          ),
        ),
      ],
    );
  }
}

/// The month's spending against the category's limit, or a prompt to set
/// one. Tapping opens the limit sheet.
class _LimitBar extends StatelessWidget {
  const _LimitBar({
    required this.category,
    required this.limit,
    required this.spent,
    required this.color,
  });

  final Category category;
  final Money? limit;
  final Money spent;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final limit = this.limit;
    void open() => unawaited(showBudgetSheet(context, category: category));
    if (limit == null) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: open,
          icon: const Icon(Icons.flag_outlined, size: 18),
          label: Text(l10n.categoryPageSetLimit),
        ),
      );
    }
    final progress = limit.isPositive ? spent.minor / limit.minor : 0.0;
    final over = spent - limit;
    return InkWell(
      onTap: open,
      borderRadius: BorderRadius.circular(Radii.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.categoryPageLimit,
                  style: AppType.caption.copyWith(color: c.inkMuted),
                ),
              ),
              Text(
                over.isPositive
                    ? l10n.budgetsOverBy(MoneyFormat.format(over))
                    : l10n.budgetsSpentOf(
                        MoneyFormat.format(spent),
                        MoneyFormat.format(limit),
                      ),
                style: AppType.caption.copyWith(
                  color: over.isPositive ? c.expense : c.inkMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress.clamp(0, 1).toDouble(),
              minHeight: 8,
              color: over.isPositive ? c.expense : color,
              backgroundColor: c.hairline,
            ),
          ),
        ],
      ),
    );
  }
}

/// Six bars, one per month; the selected month is full colour.
class _MonthBars extends StatelessWidget {
  const _MonthBars({
    required this.months,
    required this.totals,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final List<DateTime> months;
  final Map<DateTime, Money> totals;
  final DateTime selected;
  final Color color;
  final ValueChanged<DateTime> onTap;

  static const _barHeight = 96.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final max = totals.values.fold<int>(0, (m, t) => t.minor > m ? t.minor : m);
    final now = DateTime.now();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final m in months)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: m.isAfter(now) ? null : () => onTap(m),
              child: Column(
                children: [
                  SizedBox(
                    height: _barHeight,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        width: 22,
                        height: max == 0
                            ? 2
                            : (totals[m]!.minor / max * _barHeight).clamp(
                                2,
                                _barHeight,
                              ),
                        decoration: BoxDecoration(
                          color: m == selected
                              ? color
                              : color.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: Space.sm),
                  Text(
                    DateFormat('MMM').format(m),
                    style: AppType.caption.copyWith(
                      color: m == selected ? c.ink : c.inkMuted,
                      fontWeight: m == selected ? FontWeight.w600 : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
