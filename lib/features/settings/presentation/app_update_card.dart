import 'package:flutter/material.dart';

import '../../../core/utils/app_feedback.dart';
import '../data/app_update_service.dart';

class AppUpdateCard extends StatefulWidget {
  const AppUpdateCard({super.key});

  @override
  State<AppUpdateCard> createState() => _AppUpdateCardState();
}

class _AppUpdateCardState extends State<AppUpdateCard> {
  final _service = AppUpdateService();
  InstalledApp? _installed;
  bool _busy = false;
  bool _downloaded = false;
  double? _progress;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final installed = await _service.installedApp();
      if (mounted) setState(() => _installed = installed);
    } catch (_) {
      // A failed version lookup can be retried when checking for updates.
    }
  }

  Future<void> _install() async {
    if (!await _service.install() && mounted) {
      AppFeedback.info(
        context,
        'Allow installs from KrocPDF, then tap Install update again.',
      );
    }
  }

  Future<void> _checkForUpdates() async {
    setState(() => _busy = true);
    try {
      if (_downloaded) {
        await _install();
        return;
      }

      final installed = _installed ?? await _service.installedApp();
      if (!mounted) return;
      setState(() => _installed = installed);
      final update = await _service.check(installed);
      if (!mounted) return;

      if (update == null) {
        AppFeedback.info(context, 'No newer release available.');
        return;
      }

      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Update to ${update.version}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Download ${(update.size / (1024 * 1024)).toStringAsFixed(1)} MB from GitHub?',
                ),
                if (update.notes.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(update.notes),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Download'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;

      setState(() => _progress = 0);
      await _service.download(update, (fraction) {
        if (mounted) setState(() => _progress = fraction);
      });
      if (!mounted) return;
      setState(() => _downloaded = true);
      await _install();
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() => _downloaded = false);
      AppFeedback.error(context, e.message);
    } catch (_) {
      if (!mounted) return;
      // A missing cached APK or failed installation should allow a fresh check.
      setState(() => _downloaded = false);
      AppFeedback.error(
        context,
        'Unable to complete the update. Check your connection and try again.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_busy,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outline),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Version',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                ),
                Text(_installed?.version ?? '—'),
              ],
            ),
            const SizedBox(height: 12),
            if (_progress != null) ...[
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 8),
              Text('Downloading ${(_progress! * 100).toStringAsFixed(0)}%'),
            ] else ...[
              Text(
                _downloaded
                    ? 'If prompted, allow installs from KrocPDF in Android settings.'
                    : 'Checks GitHub only when requested. No documents are shared.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _checkForUpdates,
                  icon: const Icon(Icons.system_update_outlined),
                  label: Text(
                    _busy
                        ? 'Checking…'
                        : _downloaded
                        ? 'Install update'
                        : 'Check for updates',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
