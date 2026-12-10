import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/sheet.dart';
import '../../app/theme/theme.dart';
import '../../core/money/money.dart';
import '../../core/money/money_format.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/primary_button.dart';
import '../../data/db/app_database.dart';
import '../../data/db/database_provider.dart';
import '../../l10n/app_localizations.dart';
import '../categories/category_label.dart';
import 'receipts_repository.dart';

final _day = DateFormat('d MMM y');

final _receiptsProvider = StreamProvider.family<List<ReceiptView>, String>(
  (ref, query) => ref.watch(receiptsRepositoryProvider).watchAll(query: query),
);

final _receiptProvider = StreamProvider.family<ReceiptView?, String>(
  (ref, id) => ref.watch(receiptsRepositoryProvider).watchOne(id),
);

final _forExpenseProvider = StreamProvider.family<List<Receipt>, String>(
  (ref, txId) =>
      ref.watch(receiptsRepositoryProvider).watchForTransaction(txId),
);

final _photoProvider = FutureProvider.family<File, String>(
  (ref, fileName) => ref.watch(receiptFilesProvider).file(fileName),
);

/// Asks camera or gallery, then picks a photo, shrunk to a sensible size
/// (a bill stays readable at 2000 px). Null if the user backs out.
Future<String?> pickReceiptPhoto(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  final source = await showAppSheet<ImageSource>(
    context: context,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.photo_camera_rounded),
          title: Text(l10n.receiptsCamera),
          onTap: () => Navigator.of(context).pop(ImageSource.camera),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library_rounded),
          title: Text(l10n.receiptsGallery),
          onTap: () => Navigator.of(context).pop(ImageSource.gallery),
        ),
        const SizedBox(height: Space.md),
      ],
    ),
  );
  if (source == null) return null;
  try {
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 2000,
      maxHeight: 2000,
      imageQuality: 80,
    );
    return picked?.path;
  } on Object {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.receiptPhotoFailed)));
    }
    return null;
  }
}

/// Photo first, then details. [transactionId] pre-links it to an expense.
Future<void> addReceipt(
  BuildContext context, {
  TransactionRecord? expense,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final path = await pickReceiptPhoto(context);
  if (path == null || !context.mounted) return;
  final draft = await showAppSheet<ReceiptDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ReceiptEditor(photo: File(path), expense: expense),
  );
  if (draft == null) return;
  await container.read(receiptsRepositoryProvider).add(path, draft);
}

/// A receipt photo, or a calm placeholder when the file isn't on this phone
/// (e.g. after restoring a backup on a new phone).
class ReceiptPhoto extends ConsumerWidget {
  const ReceiptPhoto(
    this.fileName, {
    super.key,
    this.size,
    this.fit = BoxFit.cover,
  });

  final String fileName;

  /// Square thumbnail size; null fills the space given.
  final double? size;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final file = ref.watch(_photoProvider(fileName)).value;
    final missing = Container(
      width: size,
      height: size ?? 200,
      color: c.surfaceRaised,
      alignment: Alignment.center,
      child: Icon(
        Icons.image_not_supported_rounded,
        color: c.inkMuted,
        size: size == null ? 40 : 22,
      ),
    );
    if (file == null) return SizedBox(width: size, height: size);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image.file(
      file,
      width: size,
      height: size,
      fit: fit,
      cacheWidth: size == null ? null : (size! * dpr).round(),
      errorBuilder: (_, _, _) => missing,
    );
  }
}

/// More → Receipts.
class ReceiptsScreen extends ConsumerStatefulWidget {
  const ReceiptsScreen({super.key});

  @override
  ConsumerState<ReceiptsScreen> createState() => _ReceiptsScreenState();
}

class _ReceiptsScreenState extends ConsumerState<ReceiptsScreen> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final receipts = ref.watch(_receiptsProvider(_query)).value;
    final searching = _query.isNotEmpty;

    final Widget body;
    if (receipts == null) {
      body = const SizedBox.shrink();
    } else if (receipts.isEmpty && !searching) {
      body = EmptyState(
        icon: Icons.receipt_long_rounded,
        title: l10n.receiptsEmptyTitle,
        message: l10n.receiptsEmptyBody,
        action: PrimaryButton(
          label: l10n.receiptsAdd,
          icon: Icons.add_a_photo_rounded,
          tone: ButtonTone.accent,
          onPressed: () => unawaited(addReceipt(context)),
        ),
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.screen,
          Space.sm,
          Space.screen,
          120,
        ),
        children: [
          TextField(
            controller: _search,
            decoration: InputDecoration(
              hintText: l10n.receiptsSearch,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: searching
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                    )
                  : null,
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: Space.lg),
          if (receipts.isEmpty)
            Text(
              l10n.receiptsNoMatch,
              style: AppType.body.copyWith(color: c.inkMuted),
            ),
          for (final v in receipts) _ReceiptTile(view: v),
          const SizedBox(height: Space.xl),
          Text(
            l10n.receiptsPhotosNote,
            style: AppType.caption.copyWith(color: c.inkMuted),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n.receiptsTitle)),
      body: body,
      floatingActionButton: receipts == null || (receipts.isEmpty && !searching)
          ? null
          : FloatingActionButton.extended(
              onPressed: () => unawaited(addReceipt(context)),
              icon: const Icon(Icons.add_a_photo_rounded),
              label: Text(l10n.receiptsAdd),
            ),
    );
  }
}

class _ReceiptTile extends StatelessWidget {
  const _ReceiptTile({required this.view});

  final ReceiptView view;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final r = view.receipt;
    final amount = r.amount ?? view.expense?.amount;
    return InkWell(
      borderRadius: BorderRadius.circular(Radii.md),
      onTap: () => unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ReceiptDetailScreen(receiptId: r.id),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.md),
              child: ReceiptPhoto(r.fileName, size: 56),
            ),
            const SizedBox(width: Space.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.note ?? l10n.receiptUntitled,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.bodyStrong.copyWith(color: c.ink),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        _day.format(r.issuedAt),
                        style: AppType.caption.copyWith(color: c.inkMuted),
                      ),
                      if (view.expense != null) ...[
                        const SizedBox(width: Space.sm),
                        Icon(Icons.link_rounded, size: 14, color: c.inkMuted),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (amount != null)
              Text(
                MoneyFormat.format(Money(amount)),
                style: AppType.bodyStrong.copyWith(color: c.ink),
              ),
          ],
        ),
      ),
    );
  }
}

/// One receipt: the photo (tap to zoom), its details, edit, share, delete.
class ReceiptDetailScreen extends ConsumerWidget {
  const ReceiptDetailScreen({super.key, required this.receiptId});

  final String receiptId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final view = ref.watch(_receiptProvider(receiptId)).value;
    if (view == null) {
      return Scaffold(appBar: AppBar());
    }
    final r = view.receipt;
    final file = ref.watch(_photoProvider(r.fileName)).value;
    final hasPhoto = file != null && file.existsSync();
    final container = ProviderScope.containerOf(context, listen: false);

    Future<void> edit() async {
      final draft = await showAppSheet<ReceiptDraft>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _ReceiptEditor(
          photo: hasPhoto ? file : null,
          existing: r,
          expense: view.expense,
        ),
      );
      if (draft != null) {
        await container.read(receiptsRepositoryProvider).update(r.id, draft);
      }
    }

    Future<void> delete() async {
      final navigator = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.receiptDeleteTitle),
          content: Text(l10n.receiptDeleteBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.commonCancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(foregroundColor: c.expense),
              child: Text(l10n.commonDelete),
            ),
          ],
        ),
      );
      if (ok != true) return;
      navigator.pop();
      await container.read(receiptsRepositoryProvider).delete(r.id);
      messenger.showSnackBar(SnackBar(content: Text(l10n.receiptDeleted)));
    }

    final amount = r.amount;
    return Scaffold(
      appBar: AppBar(
        title: Text(r.note ?? l10n.receiptUntitled),
        actions: [
          if (hasPhoto)
            IconButton(
              tooltip: l10n.receiptShare,
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: () => unawaited(
                SharePlus.instance.share(
                  ShareParams(files: [XFile(file.path)], text: r.note),
                ),
              ),
            ),
          IconButton(
            tooltip: l10n.receiptEdit,
            icon: const Icon(Icons.edit_rounded),
            onPressed: () => unawaited(edit()),
          ),
          IconButton(
            tooltip: l10n.commonDelete,
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () => unawaited(delete()),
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
          GestureDetector(
            onTap: hasPhoto
                ? () => unawaited(
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        fullscreenDialog: true,
                        builder: (_) => _PhotoViewer(file: file),
                      ),
                    ),
                  )
                : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Radii.lg),
              child: ReceiptPhoto(r.fileName, fit: BoxFit.contain),
            ),
          ),
          if (!hasPhoto && file != null) ...[
            const SizedBox(height: Space.md),
            Text(
              l10n.receiptMissingPhoto,
              style: AppType.caption.copyWith(color: c.inkMuted),
            ),
          ],
          const SizedBox(height: Space.xl),
          _DetailRow(
            icon: Icons.event_rounded,
            label: l10n.receiptDate,
            value: _day.format(r.issuedAt),
          ),
          if (amount != null)
            _DetailRow(
              icon: Icons.payments_rounded,
              label: l10n.receiptAmount,
              value: MoneyFormat.format(Money(amount)),
            ),
          _DetailRow(
            icon: Icons.link_rounded,
            label: l10n.receiptLink,
            value: view.expense == null
                ? l10n.receiptNoLink
                : _expenseLabel(view.expense!),
          ),
          if (r.note != null)
            _DetailRow(
              icon: Icons.notes_rounded,
              label: l10n.receiptNote,
              value: r.note!,
            ),
        ],
      ),
    );
  }
}

String _expenseLabel(TransactionRecord t, [String? category]) => [
  MoneyFormat.format(Money(t.amount)),
  ?category,
  ?t.note,
  _day.format(t.occurredAt),
].join(' · ');

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.inkMuted),
          const SizedBox(width: Space.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppType.caption.copyWith(color: c.inkMuted)),
                const SizedBox(height: 2),
                Text(value, style: AppType.body.copyWith(color: c.ink)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.file});

  final File file;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: InteractiveViewer(
        maxScale: 6,
        child: Center(child: Image.file(file)),
      ),
    );
  }
}

/// New or edit: note, bill date, amount, linked expense. Pops a draft.
class _ReceiptEditor extends ConsumerStatefulWidget {
  const _ReceiptEditor({this.photo, this.existing, this.expense});

  final File? photo;
  final Receipt? existing;
  final TransactionRecord? expense;

  @override
  ConsumerState<_ReceiptEditor> createState() => _ReceiptEditorState();
}

class _ReceiptEditorState extends ConsumerState<_ReceiptEditor> {
  late final _note = TextEditingController(text: widget.existing?.note);
  // A new receipt for an expense starts with the expense's amount.
  late final _amount = TextEditingController(
    text: _amountText(
      widget.existing != null
          ? widget.existing!.amount
          : widget.expense?.amount,
    ),
  );

  static String _amountText(int? minor) => minor == null
      ? ''
      : MoneyFormat.format(Money(minor), withSymbol: false).replaceAll(',', '');

  late DateTime _date =
      widget.existing?.issuedAt ?? widget.expense?.occurredAt ?? DateTime.now();
  late TransactionRecord? _expense = widget.expense;

  @override
  void dispose() {
    _note.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(
        () => _date = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _date.hour,
          _date.minute,
        ),
      );
    }
  }

  Future<void> _pickExpense() async {
    final l10n = AppLocalizations.of(context);
    final db = ref.read(appDatabaseProvider);
    final expenses = await ref
        .read(receiptsRepositoryProvider)
        .linkableExpenses(_date);
    final categories = {
      for (final c in await db.select(db.categories).get()) c.id: c,
    };
    if (!mounted) return;
    final picked = await showAppSheet<TransactionRecord>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        final c = context.colors;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          builder: (context, scroll) => ListView(
            controller: scroll,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.screen,
                  0,
                  Space.screen,
                  Space.md,
                ),
                child: Text(
                  l10n.receiptPickExpense,
                  style: AppType.titleLarge.copyWith(color: c.ink),
                ),
              ),
              if (expenses.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(Space.screen),
                  child: Text(
                    l10n.receiptNoExpenses,
                    style: AppType.body.copyWith(color: c.inkMuted),
                  ),
                ),
              for (final e in expenses)
                ListTile(
                  title: Text(
                    MoneyFormat.format(Money(e.amount)),
                    style: AppType.bodyStrong.copyWith(color: c.ink),
                  ),
                  subtitle: Text(
                    [
                      ?categories[e.categoryId]?.label(l10n),
                      ?e.note,
                      _day.format(e.occurredAt),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.of(context).pop(e),
                ),
            ],
          ),
        );
      },
    );
    if (picked != null) setState(() => _expense = picked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          Space.screen,
          0,
          Space.screen,
          Space.xxl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.existing == null ? l10n.receiptNew : l10n.receiptEdit,
              style: AppType.titleLarge.copyWith(color: c.ink),
            ),
            const SizedBox(height: Space.lg),
            if (widget.photo != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(Radii.lg),
                child: Image.file(
                  widget.photo!,
                  height: 180,
                  fit: BoxFit.cover,
                  cacheHeight: (180 * MediaQuery.devicePixelRatioOf(context))
                      .round(),
                ),
              ),
            const SizedBox(height: Space.lg),
            TextField(
              controller: _note,
              maxLength: 500,
              maxLines: 3,
              minLines: 1,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: l10n.receiptNote,
                hintText: l10n.receiptNoteHint,
                counterText: '',
              ),
            ),
            const SizedBox(height: Space.md),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(labelText: l10n.receiptAmount),
            ),
            const SizedBox(height: Space.sm),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_rounded),
              title: Text(l10n.receiptDate),
              subtitle: Text(_day.format(_date)),
              onTap: () => unawaited(_pickDate()),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link_rounded),
              title: Text(l10n.receiptLink),
              subtitle: Text(
                _expense == null
                    ? l10n.receiptNoLink
                    : _expenseLabel(_expense!),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: _expense == null
                  ? const Icon(Icons.chevron_right_rounded)
                  : TextButton(
                      onPressed: () => setState(() => _expense = null),
                      child: Text(l10n.receiptUnlink),
                    ),
              onTap: () => unawaited(_pickExpense()),
            ),
            const SizedBox(height: Space.lg),
            PrimaryButton(
              label: l10n.receiptSave,
              tone: ButtonTone.accent,
              onPressed: () => Navigator.of(context).pop<ReceiptDraft>((
                note: _note.text,
                issuedAt: _date,
                amount: Money.tryParse(_amount.text),
                transactionId: _expense?.id,
              )),
            ),
          ],
        ),
      ),
    );
  }
}

/// On an expense being edited: its receipts, and "Attach receipt".
class ExpenseReceipts extends ConsumerWidget {
  const ExpenseReceipts({super.key, required this.expense});

  final TransactionRecord expense;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final receipts = ref.watch(_forExpenseProvider(expense.id)).value ?? [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (receipts.isNotEmpty) ...[
          Text(
            l10n.receiptCount(receipts.length),
            style: AppType.label.copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: Space.sm),
          SizedBox(
            height: 64,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: receipts.length,
              separatorBuilder: (_, _) => const SizedBox(width: Space.sm),
              itemBuilder: (context, i) => GestureDetector(
                onTap: () => unawaited(
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          ReceiptDetailScreen(receiptId: receipts[i].id),
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.md),
                  child: ReceiptPhoto(receipts[i].fileName, size: 64),
                ),
              ),
            ),
          ),
          const SizedBox(height: Space.sm),
        ],
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => unawaited(addReceipt(context, expense: expense)),
            icon: const Icon(Icons.add_a_photo_rounded, size: 18),
            label: Text(l10n.receiptsAttach),
          ),
        ),
      ],
    );
  }
}
