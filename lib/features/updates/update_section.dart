import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ota_update/ota_update.dart';

import '../../app/app_info.dart';
import '../../app/theme/theme.dart';
import '../../l10n/app_localizations.dart';
import 'update_service.dart';

/// Settings → About: check GitHub for a newer Poyshik and install it.
/// Nothing runs until the user taps "Check for updates".
class UpdateSection extends StatefulWidget {
  const UpdateSection({super.key, this.service = const UpdateService()});

  final UpdateService service;

  @override
  State<UpdateSection> createState() => _UpdateSectionState();
}

enum _Phase {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  installing,
  failed,
}

class _UpdateSectionState extends State<UpdateSection> {
  _Phase _phase = _Phase.idle;
  AppUpdate? _update;
  int _progress = 0;
  String? _error;

  /// Short technical detail under the message ("HTTP 403").
  String? _errorDetail;
  StreamSubscription<OtaEvent>? _download;

  @override
  void dispose() {
    unawaited(_download?.cancel());
    super.dispose();
  }

  Future<void> _check() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _phase = _Phase.checking;
      _error = null;
      _errorDetail = null;
    });
    try {
      final update = await widget.service.check();
      if (!mounted) return;
      setState(() {
        _update = update;
        _phase = update == null ? _Phase.upToDate : _Phase.available;
      });
    } on Object catch (e) {
      if (!mounted) return;
      final problem = classifyUpdateError(e);
      setState(() {
        _phase = _Phase.failed;
        _error = switch (problem.problem) {
          UpdateProblem.offline => l10n.updateOffline,
          UpdateProblem.slow => l10n.updateSlow,
          UpdateProblem.busy => l10n.updateBusy,
          UpdateProblem.secure => l10n.updateSecure,
          UpdateProblem.server => l10n.updateServer,
          UpdateProblem.unexpected => l10n.updateUnexpected,
        };
        _errorDetail = problem.detail;
      });
    }
  }

  void _install() {
    final update = _update;
    if (update == null) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
    });
    _download = OtaUpdate()
        .execute(
          update.downloadUrl,
          destinationFilename: 'poyshik-${update.version}.apk',
          sha256checksum: update.sha256,
        )
        .listen(
          (event) {
            if (!mounted) return;
            setState(() {
              switch (event.status) {
                case OtaStatus.DOWNLOADING:
                  _progress = int.tryParse(event.value ?? '') ?? _progress;
                case OtaStatus.INSTALLING:
                case OtaStatus.INSTALLATION_DONE:
                  _phase = _Phase.installing;
                case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
                  _phase = _Phase.failed;
                  _error = l10n.updatePermission;
                case OtaStatus.CHECKSUM_ERROR:
                  _phase = _Phase.failed;
                  _error = l10n.updateChecksum;
                case OtaStatus.CANCELED:
                  _phase = _Phase.available;
                case OtaStatus.ALREADY_RUNNING_ERROR:
                  break;
                case OtaStatus.DOWNLOAD_ERROR:
                case OtaStatus.INSTALLATION_ERROR:
                case OtaStatus.INTERNAL_ERROR:
                  _phase = _Phase.failed;
                  _error = l10n.updateDownloadFailed;
              }
            });
          },
          onError: (Object _) {
            if (!mounted) return;
            setState(() {
              _phase = _Phase.failed;
              _error = l10n.updateDownloadFailed;
            });
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final update = _update;

    final Widget status = switch (_phase) {
      _Phase.idle => const SizedBox.shrink(),
      _Phase.checking => _Line(
        icon: const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        text: l10n.updateChecking,
      ),
      _Phase.upToDate => _Line(
        icon: Icon(Icons.check_circle_rounded, size: 20, color: c.income),
        text: l10n.updateLatest(kAppVersion),
      ),
      _Phase.failed => _Line(
        icon: Icon(Icons.error_outline_rounded, size: 20, color: c.expense),
        text: _error ?? l10n.updateCheckFailed,
        detail: _errorDetail == null
            ? null
            : l10n.updateErrorDetail(_errorDetail!),
      ),
      _Phase.available || _Phase.downloading || _Phase.installing =>
        update == null
            ? const SizedBox.shrink()
            : _Available(
                update: update,
                phase: _phase,
                progress: _progress,
                onInstall: _install,
              ),
    };

    final busy =
        _phase == _Phase.checking ||
        _phase == _Phase.downloading ||
        _phase == _Phase.installing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.updateTitle,
                style: AppType.bodyStrong.copyWith(color: c.ink),
              ),
            ),
            if (_phase != _Phase.available &&
                _phase != _Phase.downloading &&
                _phase != _Phase.installing)
              TextButton.icon(
                onPressed: busy ? null : () => unawaited(_check()),
                icon: const Icon(Icons.system_update_rounded, size: 18),
                label: Text(l10n.updateCheck),
              ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.only(top: _phase == _Phase.idle ? 0 : Space.sm),
            child: status,
          ),
        ),
        const SizedBox(height: Space.sm),
        Text(
          l10n.updatePrivacy,
          style: AppType.caption.copyWith(color: c.inkSubtle),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text, this.detail});

  final Widget icon;
  final String text;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        icon,
        const SizedBox(width: Space.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: AppType.label.copyWith(color: c.inkMuted)),
              if (detail != null) ...[
                const SizedBox(height: 2),
                SelectableText(
                  detail!,
                  style: AppType.caption.copyWith(color: c.inkSubtle),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// "Poyshik 1.3.0 is available", what's new, and the install button with
/// download progress.
class _Available extends StatelessWidget {
  const _Available({
    required this.update,
    required this.phase,
    required this.progress,
    required this.onInstall,
  });

  final AppUpdate update;
  final _Phase phase;
  final int progress;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final mb = (update.sizeBytes / (1024 * 1024)).toStringAsFixed(1);
    // Release notes are Markdown on GitHub; show them as plain lines.
    final notes = update.notes
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'\*\*|__|`'), '').trim())
        .where((l) => l.isNotEmpty)
        .take(8)
        .join('\n');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Space.lg),
      decoration: BoxDecoration(
        color: c.brand.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.updateAvailable(update.version),
            style: AppType.bodyStrong.copyWith(color: c.ink),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: Space.sm),
            Text(
              notes,
              style: AppType.caption.copyWith(color: c.inkMuted, height: 1.5),
            ),
          ],
          const SizedBox(height: Space.md),
          if (phase == _Phase.available)
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onInstall,
                icon: const Icon(Icons.download_rounded),
                label: Text(
                  update.sizeBytes > 0
                      ? l10n.updateInstall(mb)
                      : l10n.updateInstallNoSize,
                ),
              ),
            )
          else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.pill),
              child: LinearProgressIndicator(
                value: phase == _Phase.installing ? null : progress / 100,
                minHeight: 6,
              ),
            ),
            const SizedBox(height: Space.xs),
            Text(
              phase == _Phase.installing
                  ? l10n.updateInstalling
                  : l10n.updateDownloading(progress),
              style: AppType.caption.copyWith(color: c.inkMuted),
            ),
          ],
          const SizedBox(height: Space.sm),
          Text(
            l10n.updateFirstTime,
            style: AppType.caption.copyWith(color: c.inkSubtle),
          ),
        ],
      ),
    );
  }
}
