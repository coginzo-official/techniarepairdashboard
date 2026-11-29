import 'package:flutter/material.dart';

import '../db/app_db.dart';
import '../services/update_service.dart';
import 'common.dart';

/// "App updates" box for Settings: shows the current version, checks the
/// update link, and installs a newer version with one click (no reinstall).
class UpdatePanel extends StatefulWidget {
  const UpdatePanel({super.key});
  @override
  State<UpdatePanel> createState() => _UpdatePanelState();
}

class _UpdatePanelState extends State<UpdatePanel> {
  final _db = AppDb.instance;
  late final TextEditingController _url =
      TextEditingController(text: _db.setting('update_url'));
  bool _busy = false;
  bool _checked = false;
  double? _progress;
  String? _error;
  UpdateInfo? _info;

  @override
  void initState() {
    super.initState();
    // Look for an update as soon as Settings is opened.
    if (_url.text.trim().isNotEmpty) _check(silent: true);
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _check({bool silent = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _db.saveSettings({'update_url': _url.text.trim()});
      final info = await UpdateService.check(_url.text);
      if (!mounted) return;
      setState(() {
        _info = info;
        _checked = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = silent ? null : e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() async {
    final info = _info;
    if (info == null) return;
    final ok = await confirm(context, 'Install update ${info.version}?',
        'The app will close, update itself and open again. Your data is not touched.');
    if (!ok) return;
    setState(() {
      _busy = true;
      _error = null;
      _progress = 0;
    });
    try {
      final f = await UpdateService.download(info,
          onProgress: (v) => mounted ? setState(() => _progress = v) : null);
      await UpdateService.install(f, info);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _busy = false;
        _progress = null;
      });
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
        Field('Update link (the update.json address)', _url),
        const SizedBox(height: 12),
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
        if (_progress != null) ...[
          const SizedBox(height: 10),
          LinearProgressIndicator(value: _progress),
        ],
        const SizedBox(height: 12),
        Row(children: [
          OutlinedButton.icon(
              onPressed: _busy ? null : () => _check(),
              icon: const Icon(Icons.refresh),
              label: const Text('Check for updates')),
          const SizedBox(width: 10),
          if (newer != null)
            FilledButton.icon(
                onPressed: _busy ? null : _install,
                icon: const Icon(Icons.system_update_alt),
                label: const Text('Update now')),
        ]),
      ]),
    );
  }
}
