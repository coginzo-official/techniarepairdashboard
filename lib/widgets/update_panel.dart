import 'package:flutter/material.dart';

import '../services/print_service.dart';
import '../services/update_service.dart';
import 'common.dart';

/// Downloads and installs [info], showing a progress dialog. The app closes
/// itself and the installer reopens it.
Future<void> runUpdate(BuildContext context, UpdateInfo info) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = context;
  final progress = ValueNotifier<double?>(null); // null = unknown size
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text('Updating to ${info.version}'),
        content: ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (_, v, __) =>
              Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(value: v),
            const SizedBox(height: 10),
            const Text('Downloading... the app will restart by itself.'),
          ]),
        ),
      ),
    ),
  );
  try {
    final f = await UpdateService.download(info,
        onProgress: (v) => progress.value = v);
    await UpdateService.install(f, info);
  } catch (e) {
    navigator.pop(); // close the progress dialog
    if (messenger.mounted) toast(messenger, e.toString(), error: true);
  }
}

bool _promptShown = false;

/// Called once after the app starts: if a newer version exists, asks the user
/// whether to install it now. Silent when up to date or offline.
Future<void> promptUpdateIfAny() async {
  if (_promptShown) return;
  try {
    final info = await UpdateService.check(kUpdateManifestUrl);
    // navKey.currentContext is the Navigator's OWN context, which has no
    // Navigator above it, so showDialog failed silently. Use the overlay.
    final ctx = PrintService.navKey.currentState?.overlay?.context;
    if (info == null || ctx == null || !ctx.mounted) return;
    _promptShown = true;
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (dctx) => AlertDialog(
        title: Text('New version ${info.version} available'),
        content: Text(info.notes.isEmpty
            ? 'Install it now? The app restarts by itself and your data is not touched.'
            : '${info.notes}\n\nInstall it now? The app restarts by itself and your data is not touched.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dctx, false), child: const Text('Later')),
          FilledButton(onPressed: () => Navigator.pop(dctx, true), child: const Text('Update now')),
        ],
      ),
    );
    if (ok == true && ctx.mounted) await runUpdate(ctx, info);
  } catch (_) {
    // offline or server problem: stay quiet, Settings has a manual check.
  }
}

/// "App updates" box for Settings: shows the version and updates with one click.
class UpdatePanel extends StatefulWidget {
  const UpdatePanel({super.key});
  @override
  State<UpdatePanel> createState() => _UpdatePanelState();
}

class _UpdatePanelState extends State<UpdatePanel> {
  bool _busy = false;
  bool _checked = false;
  String? _error;
  UpdateInfo? _info;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final info = await UpdateService.check(kUpdateManifestUrl);
      if (!mounted) return;
      setState(() {
        _info = info;
        _checked = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _info = null;
        _checked = false;
        _error = 'Could not check for updates: $e';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final newer = _info;
    return Panel(
      title: 'App updates',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.info_outline, size: 18),
          const SizedBox(width: 8),
          Text('Installed version: $kAppVersion',
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 12),
        if (_busy && !_checked) const LinearProgressIndicator(),
        if (newer != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: Colors.green.shade50,
                border: Border.all(color: Colors.green.shade300),
                borderRadius: BorderRadius.circular(8)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Update available: version ${newer.version}',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              if (newer.notes.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(newer.notes),
              ],
            ]),
          )
        else if (_checked && _error == null)
          Text('You have the latest version.',
              style: TextStyle(color: Colors.green.shade700)),
        if (_error != null)
          Text(_error!, style: TextStyle(color: Colors.red.shade700)),
        const SizedBox(height: 12),
        Row(children: [
          OutlinedButton.icon(
              onPressed: _busy ? null : _check,
              icon: const Icon(Icons.refresh),
              label: const Text('Check for updates')),
          const SizedBox(width: 10),
          if (newer != null)
            FilledButton.icon(
                onPressed: _busy ? null : () => runUpdate(context, newer),
                icon: const Icon(Icons.system_update_alt),
                label: const Text('Update now')),
        ]),
      ]),
    );
  }
}