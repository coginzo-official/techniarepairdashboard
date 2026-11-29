import 'package:flutter/material.dart';

import '../db/app_db.dart';
import '../models/models.dart';
import '../widgets/common.dart';

const _palette = <int>[
  0xFF1565C0, 0xFF6A1B9A, 0xFFEF6C00, 0xFFC62828, 0xFF00838F, 0xFF2E7D32,
  0xFF546E7A, 0xFF8D6E63, 0xFFAD1457, 0xFF283593, 0xFF558B2F, 0xFFF9A825,
];

/// Settings > Repair Statuses. Changes are saved immediately.
class StatusEditor extends StatefulWidget {
  const StatusEditor({super.key});
  @override
  State<StatusEditor> createState() => _StatusEditorState();
}

class _StatusEditorState extends State<StatusEditor> {
  final db = AppDb.instance;
  final _new = TextEditingController();
  late List<StatusDef> _list = List.of(StatusConfig.instance.all);

  // Fixed positions: first = Received, last three = Ready / Delivered / Returned.
  StatusDef get _head => _list.first;
  List<StatusDef> get _mid => _list.sublist(1, _list.length - 3);
  List<StatusDef> get _tail => _list.sublist(_list.length - 3);

  @override
  void dispose() {
    _new.dispose();
    super.dispose();
  }

  Future<void> _commit(List<StatusDef> l) async {
    final fixed = StatusConfig.normalize(l);
    await db.saveSettings({'statuses_json': StatusConfig.encode(fixed)});
    if (mounted) setState(() => _list = List.of(StatusConfig.instance.all));
  }

  String? _validate(String name, {String? except}) {
    final n = name.trim();
    if (n.isEmpty) return 'Enter a status name.';
    if (n.length > 24) return 'Keep it under 24 characters.';
    final lower = n.toLowerCase();
    for (final s in _list) {
      if (s.name != except && s.name.toLowerCase() == lower) return '"$n" already exists.';
    }
    return null;
  }

  Future<void> _add() async {
    final err = _validate(_new.text);
    if (err != null) {
      toast(context, err, error: true);
      return;
    }
    final color = _palette[(_mid.length + 3) % _palette.length];
    final mid = [..._mid, StatusDef(_new.text.trim(), color)];
    _new.clear();
    await _commit([_head, ...mid, ..._tail]);
  }

  Future<void> _reorder(int oldI, int newI) async {
    final mid = List.of(_mid);
    if (newI > oldI) newI -= 1;
    mid.insert(newI, mid.removeAt(oldI));
    await _commit([_head, ...mid, ..._tail]);
  }

  Future<void> _pickColor(StatusDef s) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Colour for "${s.name}"'),
        content: SizedBox(
          width: 300,
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (final c in _palette)
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => Navigator.pop(ctx, c),
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: c == s.color ? Colors.black87 : Colors.transparent, width: 3),
                  ),
                ),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
      ),
    );
    if (picked == null) return;
    await _commit([for (final x in _list) x.name == s.name ? x.copyWith(color: picked) : x]);
  }

  Future<void> _rename(StatusDef s) async {
    final ctl = TextEditingController(text: s.name);
    String? err;
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Rename status'),
          content: SizedBox(
            width: 320,
            child: TextField(
              controller: ctl,
              autofocus: true,
              decoration: InputDecoration(labelText: 'Status name', errorText: err),
              onSubmitted: (_) => Navigator.pop(ctx, ctl.text),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final e = _validate(ctl.text, except: s.name);
                if (e != null) {
                  setS(() => err = e);
                } else {
                  Navigator.pop(ctx, ctl.text);
                }
              },
              child: const Text('Rename'),
            ),
          ],
        ),
      ),
    );
    if (newName == null || newName.trim() == s.name) return;
    final n = newName.trim();
    await db.renameStatus(s.name, n);
    await _commit([for (final x in _list) x.name == s.name ? x.copyWith(name: n) : x]);
    if (mounted) toast(context, 'Renamed to "$n". Existing jobs were updated.');
  }

  Future<void> _delete(StatusDef s) async {
    final used = await db.countJobsWithStatus(s.name);
    if (!mounted) return;
    if (used > 0) {
      toast(context,
          '$used job(s) are currently "${s.name}". Move them to another status first.',
          error: true);
      return;
    }
    if (!await confirm(context, 'Delete status', 'Remove "${s.name}" from the status list?')) return;
    await _commit([for (final x in _list) if (x.name != s.name) x]);
  }

  Future<void> _reset() async {
    final defaults = StatusConfig.defaults;
    for (final s in _list) {
      if (defaults.any((d) => d.name == s.name)) continue;
      final used = await db.countJobsWithStatus(s.name);
      if (!mounted) return;
      if (used > 0) {
        toast(context,
            'Cannot reset: $used job(s) are "${s.name}". Move them to another status first.',
            error: true);
        return;
      }
    }
    if (!await confirm(context, 'Reset statuses',
        'Restore the original status list, order and colours? Your custom statuses will be removed.')) {
      return;
    }
    await _commit(List.of(defaults));
  }

  Widget _dot(StatusDef s) => Tooltip(
        message: 'Change colour',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => _pickColor(s),
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(color: Color(s.color), shape: BoxShape.circle),
          ),
        ),
      );

  Widget _lockedTile(StatusDef s) => ListTile(
        dense: true,
        leading: _dot(s),
        title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600)),
        trailing: Text('Built-in', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
      );

  @override
  Widget build(BuildContext context) {
    final mid = _mid;
    return Panel(
      title: 'Repair statuses',
      trailing: TextButton.icon(
          onPressed: _reset, icon: const Icon(Icons.restore, size: 18), label: const Text('Reset to default')),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          'Received, Repairing, Ready, Delivered and Returned are built in - the app uses them '
          'for receipts, payments and reports, so they cannot be removed or renamed (you can change '
          'their colour). Add your own steps below; they appear between Received and Ready. '
          'Changes are saved automatically.',
          style: TextStyle(color: Colors.grey.shade700, fontSize: 12.5),
        ),
        const SizedBox(height: 12),
        _lockedTile(_head),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: mid.length,
          onReorder: _reorder,
          itemBuilder: (_, i) {
            final s = mid[i];
            return ListTile(
              key: ValueKey(s.name),
              dense: true,
              leading: _dot(s),
              title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: s.core ? const Text('Built-in', style: TextStyle(fontSize: 11.5)) : null,
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (!s.core) ...[
                  IconButton(
                      tooltip: 'Rename',
                      onPressed: () => _rename(s),
                      icon: const Icon(Icons.edit_outlined, size: 20)),
                  IconButton(
                      tooltip: 'Delete',
                      onPressed: () => _delete(s),
                      icon: const Icon(Icons.delete_outline, size: 20)),
                ],
                ReorderableDragStartListener(
                    index: i,
                    child: const Padding(
                        padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle, size: 20))),
              ]),
            );
          },
        ),
        for (final s in _tail) _lockedTile(s),
        const Divider(height: 28),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _new,
              onSubmitted: (_) => _add(),
              decoration: const InputDecoration(
                  labelText: 'New status', hintText: 'e.g. Waiting for customer approval'),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add')),
        ]),
        const SizedBox(height: 6),
        Text('Tip: drag the handle to change the order in which statuses are listed.',
            style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
      ]),
    );
  }
}
