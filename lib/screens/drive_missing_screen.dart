import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../db/app_db.dart';

/// Shown at start-up when the optional external data folder (USB / external
/// drive) is not available. No database is opened or created until the user
/// decides, so data can never silently split between two places.
class DriveMissingScreen extends StatefulWidget {
  final String path;
  const DriveMissingScreen({super.key, required this.path});

  @override
  State<DriveMissingScreen> createState() => _DriveMissingScreenState();
}

class _DriveMissingScreenState extends State<DriveMissingScreen> {
  bool _busy = false;
  String _msg = '';

  Future<void> _run(Future<String?> Function() job) async {
    setState(() {
      _busy = true;
      _msg = '';
    });
    final err = await job();
    if (mounted) {
      setState(() {
        _busy = false;
        if (err != null) _msg = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = AppDb.instance;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.usb_off, size: 44, color: Colors.orange),
                const SizedBox(height: 12),
                const Text('Data drive not found',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text('The app is set to keep its data here, but this folder is not available:'),
                const SizedBox(height: 6),
                SelectableText(widget.path, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                const Text('Plug in the USB / external drive, then press Try again.'),
                if (_msg.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(_msg, style: const TextStyle(color: Colors.red)),
                ],
                const SizedBox(height: 18),
                if (_busy)
                  const LinearProgressIndicator()
                else
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try again'),
                      onPressed: () => _run(() async {
                        await db.init();
                        return db.driveIssue.value == null ? null : 'Still not found.';
                      }),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Choose another folder'),
                      onPressed: () async {
                        final dir = await FilePicker.platform
                            .getDirectoryPath(dialogTitle: 'Choose data folder');
                        if (dir == null) return;
                        await _run(() => db.pointToFolder(dir));
                      },
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.computer),
                      label: const Text('Use data on this PC'),
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (c) => AlertDialog(
                            title: const Text('Use data on this PC?'),
                            content: const Text(
                                'The app will use the data stored on this PC (it may be empty or older). '
                                'Your data on the drive is not deleted.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue')),
                            ],
                          ),
                        );
                        if (ok == true) {
                          await _run(() async {
                            await db.useLocalAfterMissing();
                            return null;
                          });
                        }
                      },
                    ),
                  ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
