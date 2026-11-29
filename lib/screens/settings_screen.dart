import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import '../db/app_db.dart';
import '../services/print_service.dart';
import '../services/email_service.dart';
import '../services/whatsapp_service.dart';
import '../widgets/common.dart';
import '../widgets/update_panel.dart';
import 'status_editor.dart';
import '../models/models.dart';
import '../services/pdf_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 6, vsync: this);
  final db = AppDb.instance;
  final Map<String, TextEditingController> _c = {};
  final Map<String, bool> _flags = {};
  late String _lang, _maintPaper, _cashPaper, _printer, _cashPrinter, _stickerPrinter, _logo, _style, _cashStyle;
  List<Printer> _printers = [];
  Timer? _printerPoll;

  @override
  void dispose() {
    _printerPoll?.cancel();
    super.dispose();
  }

  bool _connected(String name) {
    final m = _printers.where((x) => x.name == name);
    return m.isNotEmpty && m.first.isAvailable;
  }

  bool _isVirtual(String name) =>
      _hasWord(name, ['pdf', 'onenote', 'xps', 'fax', 'virtual']);

  bool _hasWord(String name, List<String> words) {
    final n = name.toLowerCase();
    return words.any(n.contains);
  }

  /// Fills the three printer slots from what is connected: sticker/label
  /// printer, thermal receipt printer for the final bill, and a normal
  /// (non-PDF) printer for the first receipt. Windows default as fallback.
  void _autoAssign() {
    // Only real printers: PDF / OneNote / XPS / Fax are virtual, not hardware.
    final list = _printers
        .where((x) => x.isAvailable && !_isVirtual(x.name))
        .toList();
    if (list.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No real printer found. Connect a printer (USB / network), '
              'install its driver, then press "Refresh printers".')));
      return;
    }
    Printer? pick(bool Function(Printer) f) {
      final m = list.where(f);
      return m.isEmpty ? null : m.first;
    }
    final def = list.firstWhere((x) => x.isDefault, orElse: () => list.first);
    final sticker = pick((x) => _hasWord(x.name, ['sticker', 'label', 'zebra', 'tsc', 'godex', 'tspl']));
    final bill = pick((x) => _hasWord(x.name, ['pos', 'thermal', 'receipt', 'xprinter', 'xp-', '80', '58']));
    final first = pick((x) =>
        !_hasWord(x.name, ['pdf', 'onenote', 'xps', 'fax']) &&
        x.name != sticker?.name &&
        x.name != bill?.name);
    setState(() {
      _printer = (first ?? def).name;
      _cashPrinter = (bill ?? first ?? def).name;
      _stickerPrinter = (sticker ?? bill ?? first ?? def).name;
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Printers assigned automatically - press Save to keep them.')));
  }

  Widget _status(String label, String name) {
    final empty = name.isEmpty;
    final ok = !empty && _connected(name);
    final color = empty
        ? Colors.grey
        : (!ok ? Colors.red : (_isVirtual(name) ? Colors.orange : Colors.green));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.circle, size: 11, color: color),
      const SizedBox(width: 6),
      Text(
          empty
              ? '$label: ask every time'
              : !ok
                  ? '$label: NOT connected'
                  : _isVirtual(name)
                      ? '$label: PDF file (no paper printer)'
                      : '$label: connected',
          style: TextStyle(fontSize: 12.5, color: color)),
    ]);
  }
  List<Map<String, dynamic>> _presets = [];
  String? _selMaint, _selRoll;

  static const _textKeys = [
    'shop_name', 'shop_name_ar', 'shop_address', 'shop_phone', 'shop_email',
    'currency', 'default_tax_rate', 'upi_id', 'receipt_prefix', 'terms_en',
    'terms_ar', 'thanks_msg', 'form_note_ar', 'form_note_en', 'slip_currency_label', 'slip_code', 'maint_custom_w', 'maint_custom_h', 'cashier_custom_w', 'pdf_save_folder', 'sticker_w', 'sticker_h', 'sticker_label', 'sticker_date_fmt', 'sticker_font_rn', 'sticker_font_name', 'sticker_font_info', 'sticker_problem_len', 'brevo_api_key', 'email_sender', 'email_sender_name',
    'wa_country_code', 'wa_enter_delay', 'wa_app_path', 'wa_msg_ready', 'wa_msg_delivered', 'wa_token', 'wa_phone_id', 'wa_tpl_ready', 'wa_tpl_delivered', 'wa_tpl_lang',
    'email_subject_received', 'email_body_received', 'email_subject_ready', 'email_body_ready',
    'email_subject_delivered', 'email_body_delivered', 'email_subject_returned', 'email_body_returned',
  ];
  static const _flagKeys = [
    'show_imei', 'show_accessories', 'show_signatures', 'show_terms', 'show_qr', 'show_upi_qr', 'email_enabled', 'email_attach_pdf', 'email_auto_final', 'wa_enabled', 'wa_auto_ready', 'wa_auto_delivered', 'wa_api', 'wa_use_web', 'wa_auto_enter', 'wa_return_to_app',
    'form_extra', 'slip_details', 'sticker_auto', 'pdf_autosave', 'sticker_preview', 'sticker_show_rn', 'sticker_show_date', 'sticker_show_name', 'sticker_show_device', 'sticker_show_problem', 'sticker_show_phone', 'sticker_show_barcode', 'sticker_upper',
  ];

  @override
  void initState() {
    super.initState();
    // Auto-connect: re-check the connected printers every few seconds.
    _printerPoll = Timer.periodic(const Duration(seconds: 6), (_) => _loadPrinters());
    for (final k in _textKeys) {
      _c[k] = TextEditingController(text: db.setting(k));
    }
    for (final k in _flagKeys) {
      _flags[k] = db.flag(k);
    }
    _lang = db.setting('receipt_lang');
    _maintPaper = db.setting('maint_paper');
    _style = db.setting('maint_style');
    _cashStyle = db.setting('cashier_style');
    _cashPaper = db.setting('cashier_paper');
    _printer = db.setting('printer_name');
    _cashPrinter = db.setting('cashier_printer_name');
    _stickerPrinter = db.setting('sticker_printer_name');
    _logo = db.setting('shop_logo_path');
    _loadPresets();
    _loadPrinters();
  }


  // ------------------------------------------------ saved custom paper sizes
  void _loadPresets() {
    try {
      final l = jsonDecode(db.setting('paper_presets').isEmpty ? '[]' : db.setting('paper_presets'));
      _presets = [for (final e in l as List) Map<String, dynamic>.from(e as Map)];
    } catch (_) {
      _presets = [];
    }
  }

  Future<void> _storePresets() async =>
      db.saveSettings({'paper_presets': jsonEncode(_presets)});

  Future<void> _savePreset(String kind) async {
    final isRoll = kind == 'roll';
    final w = double.tryParse(_c[isRoll ? 'cashier_custom_w' : 'maint_custom_w']!.text.trim());
    final h = isRoll ? 0.0 : double.tryParse(_c['maint_custom_h']!.text.trim());
    if (w == null || h == null || w <= 0 || (!isRoll && h <= 0)) {
      toast(context, 'Enter a valid size first.', error: true);
      return;
    }
    final suggested = isRoll ? '${_fmt(w)} mm roll' : '${_fmt(w)} x ${_fmt(h)} mm';
    final ctrl = TextEditingController(text: suggested);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save this size'),
        content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(labelText: 'Name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    setState(() {
      _presets.removeWhere((e) => e['kind'] == kind && e['name'] == name);
      _presets.add({'kind': kind, 'name': name, 'w': w, 'h': h});
      if (isRoll) { _selRoll = name; } else { _selMaint = name; }
    });
    await _storePresets();
    if (mounted) toast(context, 'Size saved.');
  }

  Future<void> _deletePreset(String kind) async {
    final name = kind == 'roll' ? _selRoll : _selMaint;
    if (name == null) return;
    setState(() {
      _presets.removeWhere((e) => e['kind'] == kind && e['name'] == name);
      if (kind == 'roll') { _selRoll = null; } else { _selMaint = null; }
    });
    await _storePresets();
  }

  String _fmt(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  Widget _presetBar(String kind) {
    final isRoll = kind == 'roll';
    final list = _presets.where((e) => e['kind'] == kind).toList();
    final sel = isRoll ? _selRoll : _selMaint;
    return Row(children: [
      Expanded(
        child: DropdownButtonFormField<String>(
          value: list.any((e) => e['name'] == sel) ? sel : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Saved sizes'),
          hint: Text(list.isEmpty ? 'None saved yet' : 'Pick a saved size'),
          items: [
            for (final e in list)
              DropdownMenuItem(
                  value: e['name'] as String,
                  child: Text(isRoll ? '${e['name']}' : '${e['name']}  (${_fmt((e['w'] as num).toDouble())} x ${_fmt((e['h'] as num).toDouble())} mm)')),
          ],
          onChanged: (v) => setState(() {
            final e = list.firstWhere((x) => x['name'] == v);
            if (isRoll) {
              _selRoll = v;
              _c['cashier_custom_w']!.text = _fmt((e['w'] as num).toDouble());
            } else {
              _selMaint = v;
              _c['maint_custom_w']!.text = _fmt((e['w'] as num).toDouble());
              _c['maint_custom_h']!.text = _fmt((e['h'] as num).toDouble());
            }
          }),
        ),
      ),
      const SizedBox(width: 8),
      OutlinedButton.icon(onPressed: () => _savePreset(kind), icon: const Icon(Icons.bookmark_add, size: 18), label: const Text('Save this size')),
      const SizedBox(width: 4),
      IconButton(tooltip: 'Delete saved size', onPressed: sel == null ? null : () => _deletePreset(kind), icon: const Icon(Icons.delete_outline)),
    ]);
  }

  Future<void> _loadPrinters() async {
    final l = await PrintService.printers();
    if (mounted) setState(() => _printers = l);
  }

  Future<void> _save() async {
    final m = <String, String>{
      for (final k in _textKeys) k: _c[k]!.text,
      for (final k in _flagKeys) k: _flags[k]! ? '1' : '0',
      'receipt_lang': _lang,
      'maint_paper': _maintPaper,
      'maint_style': _style,
      'cashier_style': _cashStyle,
      'cashier_paper': _cashPaper,
      'printer_name': _printer,
      'cashier_printer_name': _cashPrinter,
      'sticker_printer_name': _stickerPrinter,
      'shop_logo_path': _logo,
    };
    if (m['shop_name']!.trim().isEmpty) {
      toast(context, 'Shop name is required.', error: true);
      return;
    }
    String? sizeErr;
    double? num(String k) => double.tryParse(m[k]!.trim());
    if (_maintPaper == 'custom') {
      final w = num('maint_custom_w'), h = num('maint_custom_h');
      if (w == null || h == null || w < 50 || w > 600 || h < 50 || h > 900) {
        sizeErr = 'First bill custom size: width 50–600 mm and height 50–900 mm.';
      }
    }
    if (_cashPaper == 'roll_custom') {
      final w = num('cashier_custom_w');
      if (w == null || w < 30 || w > 120) {
        sizeErr = 'Cashier custom width must be between 30 and 120 mm.';
      }
    }
    if (sizeErr != null) {
      toast(context, sizeErr, error: true);
      return;
    }
    await db.saveSettings(m);
    if (!mounted) return;
    toast(context, 'Settings saved.');
    AppNav.instance.go(kScrSettings); // refresh header etc.
  }

  Future<void> _pickLogo() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = r?.files.single.path;
    if (path == null) return;
    // copy into app data so it survives if the original is moved
    final dir = await getApplicationSupportDirectory();
    final dest = p.join(dir.path, 'logo${p.extension(path)}');
    await File(path).copy(dest);
    setState(() => _logo = dest);
  }

  Future<void> _testPrint(String paper) async {
    final j = Job(
        jobNo: 'SR-TEST-0001',
        receiptNo: '${db.setting('receipt_prefix')}TEST',
        customerId: 0,
        deviceType: 'Mobile',
        brand: 'Sample',
        model: 'Device X',
        imei: '123456789012345',
        accessories: 'Charger, Case',
        problem: 'Screen crack (sample)',
        receivedAt: DateTime.now(),
        expectedAt: DateTime.now().add(const Duration(days: 2)),
        repairCharge: 500,
        partsCharge: 1500,
        taxRate: db.numSetting('default_tax_rate'));
    final cust = Customer(code: 'C-TEST', name: 'Sample Customer', phone: '+00 000 000 000');
    final pay = Payment(id: 1, jobId: 0, billNo: 'BILL-TEST', amount: 1000, method: 'Cash');
    final d = JobDetail(j, cust, [pay]);
    final doc = paper == 'sticker'
        ? ReceiptDoc.sticker(JobDetail(
            j,
            Customer(code: 'C-TEST', name: 'Sample Customer', phone: '+00 000 000 000'),
            const []))
        : paper == 'A4'
        ? ReceiptDoc(title: 'Sample maintenance receipt', fileName: 'sample_maintenance', paper: _maintPaper,
            build: () => ReceiptPdf.maintenance(d))
        : ReceiptDoc(title: 'Sample cashier receipt', fileName: 'sample_cashier', paper: _cashPaper,
            build: () => ReceiptPdf.cashier(d, pay));
    // preview uses the unsaved choices, so persist the layout-related ones first
    await db.saveSettings({
      for (final k in _textKeys) k: _c[k]!.text,
      for (final k in _flagKeys) k: _flags[k]! ? '1' : '0',
      'receipt_lang': _lang,
      'maint_paper': _maintPaper,
      'maint_style': _style,
      'cashier_style': _cashStyle,
      'cashier_paper': _cashPaper,
      'shop_logo_path': _logo,
      'sticker_w': _c['sticker_w']!.text,
      'sticker_h': _c['sticker_h']!.text,
    });
    if (mounted) await showReceiptPreview(context, doc);
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      PageHeader('Settings', actions: [
        FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('Save Changes')),
      ]),
      TabBar(
        controller: _tabs,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        tabs: const [
          Tab(text: 'Shop Details'),
          Tab(text: 'Receipts & Printing'),
          Tab(text: 'Receipt Templates'),
          Tab(text: 'Repair Statuses'),
          Tab(text: 'Email & WhatsApp'),
          Tab(text: 'Backup & Security'),
        ],
      ),
      const SizedBox(height: 12),
      Expanded(
        child: TabBarView(controller: _tabs, children: [
          _scroll(_shopTab()),
          _scroll(_printTab()),
          _scroll(_templateTab()),
          _scroll(const StatusEditor()),
          _scroll(Column(children: [_waTab(), const SizedBox(height: 16), _whatsappPanel()])),
          _scroll(Column(children: [_backupTab(), const SizedBox(height: 16), const UpdatePanel()])),
        ]),
      ),
    ]);
  }

  Widget _scroll(Widget w) => SingleChildScrollView(child: Align(alignment: Alignment.topLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 820), child: w)));

  Widget _shopTab() => Panel(
        child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Column(children: [
              Container(
                width: 120,
                height: 120,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300), borderRadius: BorderRadius.circular(10), color: Colors.white),
                child: _logo.isNotEmpty && File(_logo).existsSync()
                    ? Image.file(File(_logo))
                    : Image.asset('assets/images/logo.png'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _pickLogo, child: const Text('Change Logo')),
              if (_logo.isNotEmpty)
                TextButton(onPressed: () => setState(() => _logo = ''), child: const Text('Reset')),
            ]),
            const SizedBox(width: 20),
            Expanded(
              child: Column(children: [
                Field('Shop name', _c['shop_name']!),
                const SizedBox(height: 12),
                Field('Shop name (Arabic, optional)', _c['shop_name_ar']!),
                const SizedBox(height: 12),
                Field('Address', _c['shop_address']!),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: Field('Phone', _c['shop_phone']!)),
                  const SizedBox(width: 12),
                  Expanded(child: Field('Email', _c['shop_email']!, email: true)),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: Field('Currency symbol', _c['currency']!)),
                  const SizedBox(width: 12),
                  Expanded(child: Field('Default tax %', _c['default_tax_rate']!, number: true)),
                ]),
                const SizedBox(height: 12),
                Field('UPI ID (for the payment QR on bills, e.g. shop@upi)', _c['upi_id']!),
              ]),
            ),
          ]),
        ]),
      );

  Widget _dd(String label, String value, List<String> items, void Function(String) on,
      {Map<String, String>? names}) =>
      DropdownButtonFormField<String>(
        value: items.contains(value) ? value : items.first,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [for (final i in items) DropdownMenuItem(value: i, child: Text(names?[i] ?? i))],
        onChanged: (v) => setState(() => on(v ?? items.first)),
      );

  Widget _printTab() {
    final names = [
      '',
      ..._printers.map((e) => e.name),
      // keep an assigned printer selectable even while it is unplugged
      for (final n in {_printer, _cashPrinter, _stickerPrinter})
        if (n.isNotEmpty && !_printers.any((e) => e.name == n)) n,
    ];
    return Column(children: [
      Panel(
        title: 'Printers & paper',
        trailing: TextButton.icon(onPressed: _loadPrinters, icon: const Icon(Icons.refresh, size: 18), label: const Text('Refresh printers')),
        child: Column(children: [
          Row(children: [
            Expanded(child: _dd('1) First receipt printer (maintenance receipt)', _printer, names, (v) => _printer = v, names: {'': 'Ask every time (Print Setup window)'})),
            const SizedBox(width: 12),
            Expanded(child: _dd('2) Final bill printer (cashier receipt / invoice)', _cashPrinter, names, (v) => _cashPrinter = v, names: {'': 'Same as first receipt printer'})),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: Wrap(spacing: 18, runSpacing: 6, children: [
                _status('First receipt', _printer),
                _status('Final bill', _cashPrinter.isEmpty ? _printer : _cashPrinter),
                _status('Sticker', _stickerPrinter),
              ]),
            ),
            OutlinedButton.icon(
                onPressed: _autoAssign,
                icon: const Icon(Icons.auto_fix_high, size: 18),
                label: const Text('Auto-assign printers')),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: _dd('First bill (maintenance) design', _style, const ['form', 'detailed'], (v) => _style = v,
                  names: {'form': 'Paper-book form (Technia style)', 'detailed': 'Detailed with terms & signatures'}),
            ),
            const SizedBox(width: 12),
            Expanded(child: _dd('First bill paper size', _maintPaper, const ['A5', 'A4', 'custom'], (v) => _maintPaper = v,
                names: {'custom': 'Custom size…'})),
          ]),
          if (_maintPaper == 'custom') ...[
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Field('Custom width (mm)', _c['maint_custom_w']!, number: true)),
              const SizedBox(width: 12),
              Expanded(child: Field('Custom height (mm)', _c['maint_custom_h']!, number: true)),
              const SizedBox(width: 12),
              const Expanded(child: Text('Any size, e.g. 148 × 105 mm. A5 = 148 × 210 mm.', style: TextStyle(color: Colors.black54))),
            ]),
            const SizedBox(height: 12),
            _presetBar('maint'),
          ],
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: _dd('Cashier bill design', _cashStyle, const ['slip', 'detailed'], (v) => _cashStyle = v,
                  names: {'slip': 'Slip look (same as paper slip)', 'detailed': 'Detailed itemised bill'}),
            ),
            const SizedBox(width: 12),
            Expanded(child: Field('Currency word on slip (e.g. ريال)', _c['slip_currency_label']!)),
            const SizedBox(width: 12),
            Expanded(child: Field('Code in black bar', _c['slip_code']!)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _dd('Cashier paper size', _cashPaper, const ['80mm', '58mm', 'roll_custom'], (v) => _cashPaper = v,
                names: {'roll_custom': 'Custom roll width…'})),
            const SizedBox(width: 12),
            Expanded(
              child: _dd('Receipt language', _lang, const ['bilingual', 'english', 'arabic'], (v) => _lang = v,
                  names: {'bilingual': 'English + Arabic (RTL)', 'english': 'English only', 'arabic': 'Arabic only (RTL)'}),
            ),
          ]),
          if (_cashPaper == 'roll_custom') ...[
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Field('Custom roll width (mm)', _c['cashier_custom_w']!, number: true)),
              const SizedBox(width: 12),
              const Expanded(child: Text('Length is automatic (continuous roll). Allowed: 30–120 mm.', style: TextStyle(color: Colors.black54))),
              const Expanded(child: SizedBox()),
            ]),
            const SizedBox(height: 12),
            _presetBar('roll'),
          ],
          const SizedBox(height: 14),
          Row(children: [
            OutlinedButton.icon(onPressed: () => _testPrint('A4'), icon: const Icon(Icons.description), label: const Text('Preview first bill sample')),
            const SizedBox(width: 10),
            OutlinedButton.icon(onPressed: () => _testPrint('cashier'), icon: const Icon(Icons.receipt), label: const Text('Preview cashier sample')),
          ]),
        ]),
      ),
      const SizedBox(height: 16),
      Panel(
        title: 'Saving PDFs',
        child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(child: Field('Save folder (empty = "Receipts" folder next to the app data)', _c['pdf_save_folder']!)),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.folder_open),
              label: const Text('Browse'),
              onPressed: () async {
                final dir = await FilePicker.platform
                    .getDirectoryPath(dialogTitle: 'Choose the folder for saved PDFs');
                if (dir != null) setState(() => _c['pdf_save_folder']!.text = dir);
              },
            ),
          ]),
          const SizedBox(height: 4),
          const Align(
              alignment: Alignment.centerLeft,
              child: Text('Files are named by Job ID (SR-2026-0001). A PDF printer (e.g. Microsoft Print to PDF) saves here too, without a Save-As window.',
                  style: TextStyle(color: Colors.black54, fontSize: 12))),
          _sw('pdf_autosave', 'Save PDFs automatically (turn OFF to disable all saving)'),
        ]),
      ),
      const SizedBox(height: 16),
      Panel(
        title: 'Device sticker',
        child: Column(children: [
          Row(children: [
            Expanded(child: _dd('3) Sticker printer', _stickerPrinter, names, (v) => _stickerPrinter = v, names: {'': 'Ask every time (Windows dialog)'})),
            const SizedBox(width: 12),
            Expanded(child: Field('Sticker width (mm)', _c['sticker_w']!, number: true)),
            const SizedBox(width: 12),
            Expanded(child: Field('Sticker height (mm)', _c['sticker_h']!, number: true)),
          ]),
          _sw('sticker_auto', 'Print a sticker automatically after "Save & Print Receipt"'),
          _sw('sticker_preview', 'Show the preview window before a sticker prints (Enter = print)'),
          const Divider(),
          const Align(
              alignment: Alignment.centerLeft,
              child: Text('Sticker lines', style: TextStyle(fontWeight: FontWeight.w700))),
          _sw('sticker_show_rn', 'Receipt number'),
          _sw('sticker_show_date', 'Date'),
          _sw('sticker_show_name', 'Customer name'),
          _sw('sticker_show_device', 'Device brand'),
          _sw('sticker_show_problem', 'Problem (short)'),
          _sw('sticker_show_phone', 'Customer phone'),
          _sw('sticker_show_barcode', 'Barcode (receipt number, Code 128)'),
          _sw('sticker_upper', 'CAPITAL LETTERS'),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Field('Text before receipt no.', _c['sticker_label']!)),
            const SizedBox(width: 12),
            Expanded(child: Field('Date format (e.g. dd.MM.yyyy)', _c['sticker_date_fmt']!)),
            const SizedBox(width: 12),
            Expanded(child: Field('Max problem characters', _c['sticker_problem_len']!, number: true)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Field('Font: number / date', _c['sticker_font_rn']!, number: true)),
            const SizedBox(width: 12),
            Expanded(child: Field('Font: customer name', _c['sticker_font_name']!, number: true)),
            const SizedBox(width: 12),
            Expanded(child: Field('Font: device / problem', _c['sticker_font_info']!, number: true)),
          ]),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
                onPressed: () => _testPrint('sticker'),
                icon: const Icon(Icons.label),
                label: const Text('Preview sticker sample')),
          ),
        ]),
      ),
      const SizedBox(height: 16),
      Panel(
        title: 'Receipt fields',
        child: Column(children: [
          _sw('show_imei', 'Show IMEI / serial number'),
          _sw('show_accessories', 'Show accessories'),
          _sw('show_terms', 'Show terms & conditions'),
          _sw('show_signatures', 'Show signature boxes (A4)'),
          _sw('show_qr', 'Show QR code'),
          _sw('show_upi_qr', 'Show UPI payment QR on bills (amount = customer balance)'),
          _sw('slip_details', 'Cashier slip: also show customer, device, total and balance lines'),
          _sw('form_extra', 'Paper-book form: also show Problem / Accessories / Advance rows'),
        ]),
      ),
      const SizedBox(height: 16),
      Panel(
        title: 'Receipt numbering',
        child: _NumberingEditor(db: db, prefix: _c['receipt_prefix']!),
      ),
    ]);
  }

  Widget _sw(String k, String label) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: (k == 'show_upi_qr' && _c['upi_id']!.text.trim().isEmpty)
          ? Text('Enter your UPI ID in the Shop Details tab, or no QR will be printed',
              style: TextStyle(color: Colors.red.shade700, fontSize: 12))
          : null,
      value: _flags[k]!,
      onChanged: (v) => setState(() => _flags[k] = v));

  Widget _templateTab() => Panel(
        title: 'Editable receipt text',
        child: Column(children: [
          Field('First bill bottom note (Arabic)', _c['form_note_ar']!, maxLines: 2),
          const SizedBox(height: 12),
          Field('First bill bottom note (English, optional)', _c['form_note_en']!, maxLines: 2),
          const SizedBox(height: 12),
          Field('Terms & conditions (English)', _c['terms_en']!, maxLines: 5),
          const SizedBox(height: 12),
          Field('الشروط والأحكام (Arabic)', _c['terms_ar']!, maxLines: 5),
          const SizedBox(height: 12),
          Field('Thank-you message', _c['thanks_msg']!),
          const SizedBox(height: 14),
          Row(children: [
            OutlinedButton.icon(onPressed: () => _testPrint('A4'), icon: const Icon(Icons.visibility), label: const Text('Preview A4')),
            const SizedBox(width: 10),
            OutlinedButton.icon(onPressed: () => _testPrint('cashier'), icon: const Icon(Icons.visibility), label: const Text('Preview cashier')),
          ]),
        ]),
      );

  Widget _whatsappPanel() => Panel(
        title: 'WhatsApp messages (ready for delivery / delivered)',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              'The message goes to the phone number saved on the customer. Numbers without a country code get the one below.',
              style: TextStyle(color: Colors.grey.shade700, fontSize: 12.5)),
          const SizedBox(height: 10),
          _sw('wa_enabled', 'Enable WhatsApp messages'),
          _sw('wa_auto_ready', 'Message the customer when the device is READY for delivery'),
          _sw('wa_auto_delivered', 'Message the customer when the device is DELIVERED'),
          _sw('wa_api', 'Send automatically in the background (WhatsApp Business Cloud API). Off = WhatsApp opens with the message typed, you press Enter'),
          _sw('wa_use_web', 'Open WhatsApp Web (browser) instead of the WhatsApp desktop app'),
          _sw('wa_auto_enter', 'Browser mode: type the message AND press Enter automatically (sends without asking). WhatsApp Web must be logged in'),
          _sw('wa_return_to_app', 'After the message is sent, come back to this app automatically'),
          const SizedBox(height: 8),
          Row(children: [
            SizedBox(width: 180, child: Field('Country code (no +)', _c['wa_country_code']!, number: true)),
            const SizedBox(width: 12),
            SizedBox(width: 220, child: Field('Wait before Enter (seconds)', _c['wa_enter_delay']!, number: true)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Field('WhatsApp program path (optional - empty = Windows default)', _c['wa_app_path']!)),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.folder_open, size: 18),
              label: const Text('Browse'),
              onPressed: () async {
                final r = await FilePicker.platform.pickFiles(
                    dialogTitle: 'Choose WhatsApp.exe (or your browser)',
                    type: FileType.custom,
                    allowedExtensions: ['exe']);
                final path = r?.files.single.path;
                if (path != null) setState(() => _c['wa_app_path']!.text = path);
              },
            ),
          ]),
          const SizedBox(height: 12),
          Field('Message: ready for delivery', _c['wa_msg_ready']!, maxLines: 4),
          const SizedBox(height: 12),
          Field('Message: delivered', _c['wa_msg_delivered']!, maxLines: 4),
          const SizedBox(height: 6),
          Text('Placeholders: {name} {device} {job} {receipt} {shop} {phone} {balance} {total} {expected}',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
          const SizedBox(height: 14),
          Text('Automatic mode only (WhatsApp Business Cloud API - developers.facebook.com):',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Field('Access token', _c['wa_token']!, obscure: true),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Field('Phone number ID', _c['wa_phone_id']!)),
            const SizedBox(width: 12),
            SizedBox(width: 140, child: Field('Template language', _c['wa_tpl_lang']!)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Field('Template name: ready (optional)', _c['wa_tpl_ready']!)),
            const SizedBox(width: 12),
            Expanded(child: Field('Template name: delivered (optional)', _c['wa_tpl_delivered']!)),
          ]),
          const SizedBox(height: 6),
          Text('Leave template names empty to send the messages above as plain text (only works if the customer wrote to you in the last 24 hours). To message customers first, create approved templates with variables {{1}} name, {{2}} device, {{3}} job, {{4}} shop.',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.chat),
            label: const Text('Send test WhatsApp'),
            onPressed: () async {
              await db.saveSettings({
                for (final k in _textKeys) k: _c[k]!.text,
                for (final k in _flagKeys) k: _flags[k]! ? '1' : '0',
              });
              final waNum = TextEditingController();
              final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                        title: const Text('Send test WhatsApp'),
                        content: SizedBox(width: 340, child: Field('Phone number', waNum, number: true)),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
                        ],
                      ));
              if (ok != true) return;
              final phone = WhatsAppService.normalizePhone(waNum.text);
              if (phone == null) {
                if (mounted) toast(context, 'Enter a valid phone number.', error: true);
                return;
              }
              final r = await WhatsAppService.sendRaw(
                  phone, 'Test message from ${db.setting('shop_name')}. WhatsApp notifications are working.');
              if (mounted) toast(context, r.message, error: !r.ok);
            },
          ),
        ]),
      );

  Widget _waTab() => Panel(
        title: 'Email notifications via Brevo (needs internet)',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              'Emails are sent only to customers who gave email consent and have an email address. Create a free Brevo account, add and verify your sender address (Senders & IP), then create an API key (SMTP & API > API Keys) and paste it below.',
              style: TextStyle(color: Colors.grey.shade700, fontSize: 12.5)),
          const SizedBox(height: 10),
          _sw('email_enabled', 'Enable email notifications'),
          _sw('email_attach_pdf', 'Attach the maintenance receipt (PDF) to the "received" email'),
          _sw('email_auto_final', 'Automatically email the customer when a job is delivered or returned'),
          Field('Brevo API key', _c['brevo_api_key']!, obscure: true),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Field('Sender email (verified in Brevo)', _c['email_sender']!, email: true)),
            const SizedBox(width: 12),
            Expanded(child: Field('Sender name (default: shop name)', _c['email_sender_name']!)),
          ]),
          const SizedBox(height: 12),
          Field('Subject: job received', _c['email_subject_received']!),
          const SizedBox(height: 12),
          Field('Message: job received', _c['email_body_received']!, maxLines: 6),
          const SizedBox(height: 12),
          Field('Subject: ready for pickup', _c['email_subject_ready']!),
          const SizedBox(height: 12),
          Field('Message: ready for pickup', _c['email_body_ready']!, maxLines: 6),
          const SizedBox(height: 12),
          Field('Subject: delivered', _c['email_subject_delivered']!),
          const SizedBox(height: 12),
          Field('Message: delivered', _c['email_body_delivered']!, maxLines: 6),
          const SizedBox(height: 12),
          Field('Subject: returned (could not be repaired)', _c['email_subject_returned']!),
          const SizedBox(height: 12),
          Field('Message: returned (could not be repaired)', _c['email_body_returned']!, maxLines: 7),
          const SizedBox(height: 6),
          Text('Placeholders: {name} {device} {job} {receipt} {shop} {phone} {balance} {total} {expected}. Ready emails also support {bill} (bill details / attached-bill note; added automatically if you leave it out). Returned emails also support {reason} {fee} {refund}.',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.send),
            label: const Text('Send test email'),
            onPressed: () async {
              await db.saveSettings({
                for (final k in _textKeys) k: _c[k]!.text,
                for (final k in _flagKeys) k: _flags[k]! ? '1' : '0',
              });
              final addr = TextEditingController();
              final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                        title: const Text('Send test email'),
                        content: SizedBox(width: 340, child: Field('Send to (name@gmail.com)', addr, email: true)),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
                        ],
                      ));
              if (ok != true) return;
              if (!isValidGmail(addr.text)) {
                if (mounted) toast(context, 'Email must be like name@gmail.com (no commas or symbols).', error: true);
                return;
              }
              final r = await EmailService.send(
                  customer: Customer(code: '', name: 'Test', phone: '', email: cleanEmail(addr.text), emailConsent: true),
                  subject: 'Test email from ${db.setting('shop_name')}',
                  text: 'This is a test email from ${db.setting('shop_name')}. Email notifications are working.');
              if (mounted) toast(context, r.message, error: !r.ok);
            },
          ),
        ]),
      );

  Future<void> _chooseDataFolder() async {
    final dir = await FilePicker.platform
        .getDirectoryPath(dialogTitle: 'Choose a folder on your USB / external drive');
    if (dir == null || !mounted) return;
    final has = await db.folderHasData(dir);
    if (!mounted) return;
    final ok = await confirm(
        context,
        has ? 'Use data found in this folder?' : 'Move data to this folder?',
        has
            ? 'This folder already contains TECHNIA data. The app will use THAT data from now on. '
                'Your current data stays where it is (not deleted).'
            : 'Your current data will be copied to:\n$dir\n\nThe app will use it from there from now on. '
                'Keep the drive connected while the app is open.');
    if (!ok || !mounted) return;
    final err = await db.moveDataTo(dir, useExisting: has);
    if (!mounted) return;
    if (err != null) {
      toast(context, err, error: true);
      return;
    }
    toast(context, 'Data location changed.');
    AppNav.instance.go(kScrDashboard);
  }

  Future<void> _useDefaultFolder() async {
    final ok = await confirm(context, 'Use data on this PC?',
        'Your current data will be copied back to this PC and used from here. The copy on the drive is not deleted.');
    if (!ok || !mounted) return;
    final err = await db.useDefaultLocation();
    if (!mounted) return;
    if (err != null) {
      toast(context, err, error: true);
      return;
    }
    toast(context, 'Now using data on this PC.');
    AppNav.instance.go(kScrDashboard);
  }

  Widget _backupTab() => Column(children: [
        Panel(
          title: 'Data storage location (optional)',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(db.usingCustomLocation ? 'Currently using an external folder:' : 'Currently using the default location on this PC:',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            SelectableText(db.dataFolder, style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
            const SizedBox(height: 8),
            Text(
                'Keep your database on a USB drive or external disk, so you can carry it between PCs. '
                'Keep the drive connected while the app is open, and close the app before removing it.',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.icon(
                icon: const Icon(Icons.usb),
                label: const Text('Choose USB / external folder'),
                onPressed: _chooseDataFolder,
              ),
              if (db.usingCustomLocation)
                OutlinedButton.icon(
                  icon: const Icon(Icons.computer),
                  label: const Text('Use default location'),
                  onPressed: _useDefaultFolder,
                ),
            ]),
          ]),
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'Backup & restore',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Database: ${db.dbPath}', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
            const SizedBox(height: 12),
            Wrap(spacing: 10, children: [
              FilledButton.icon(
                icon: const Icon(Icons.backup),
                label: const Text('Backup now'),
                onPressed: () async {
                  final dir = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose backup folder');
                  if (dir == null) return;
                  final f = await db.backupTo(dir);
                  if (mounted) toast(context, 'Backup saved: $f');
                },
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.restore),
                label: const Text('Restore from backup'),
                onPressed: () async {
                  final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['db']);
                  final path = r?.files.single.path;
                  if (path == null) return;
                  if (!await confirm(context, 'Restore backup',
                      'This replaces ALL current data with the backup. Continue?')) return;
                  await db.restoreFrom(path);
                  if (mounted) {
                    toast(context, 'Backup restored.');
                    AppNav.instance.go(kScrDashboard);
                  }
                },
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 16),
        Panel(title: 'Change password', child: const _PasswordForm()),
        const SizedBox(height: 16),
        Panel(
          title: 'Reset database',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                'Deletes all customers, repair jobs, payments and receipts and starts numbering again from 1. '
                'Your login stays. A backup is saved automatically first, and your password is required.',
                style: TextStyle(color: Colors.grey.shade700, fontSize: 12.5)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red.shade700),
              icon: const Icon(Icons.delete_forever),
              label: const Text('Reset database...'),
              onPressed: _resetDatabase,
            ),
          ]),
        ),
      ]);

  Future<void> _resetDatabase() async {
    final pw = TextEditingController();
    bool sure = false, alsoSettings = false, busy = false;
    String? err;
    final done = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Reset database'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  'This permanently deletes ALL customers, jobs, payments and receipts. '
                  'A backup copy is saved first in the "Backups" folder next to the database.',
                  style: TextStyle(color: Colors.red.shade800, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              Field('Enter your password', pw, obscure: true, onChanged: (_) => setD(() => err = null)),
              if (err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(err!, style: TextStyle(color: Colors.red.shade700)),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: alsoSettings,
                onChanged: (v) => setD(() => alsoSettings = v ?? false),
                title: const Text('Also reset settings (shop details, printers, templates)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: sure,
                onChanged: (v) => setD(() => sure = v ?? false),
                title: const Text('I understand this cannot be undone'),
              ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: (!sure || busy || pw.text.isEmpty)
                  ? null
                  : () async {
                      setD(() => busy = true);
                      final r = await db.resetDatabase(AppNav.instance.user, pw.text,
                          alsoSettings: alsoSettings);
                      if (!ctx.mounted) return;
                      if (r == null) {
                        Navigator.pop(ctx, true);
                      } else {
                        setD(() {
                          busy = false;
                          err = r;
                        });
                      }
                    },
              child: Text(busy ? 'Resetting...' : 'Reset database'),
            ),
          ],
        ),
      ),
    );
    pw.dispose();
    if (done == true && mounted) {
      AppNav.instance.pendingReadyEmailJobId = null;
      AppNav.instance.focusJobId = null;
      toast(context, 'Database reset. Backup saved: ${db.lastResetBackup}');
      AppNav.instance.go(kScrDashboard);
    }
  }
}

class _NumberingEditor extends StatefulWidget {
  final AppDb db;
  final TextEditingController prefix;
  const _NumberingEditor({required this.db, required this.prefix});
  @override
  State<_NumberingEditor> createState() => _NumberingEditorState();
}

class _NumberingEditorState extends State<_NumberingEditor> {
  final _next = TextEditingController();
  @override
  void initState() {
    super.initState();
    widget.db.peekNextReceiptNumber().then((n) {
      if (mounted) _next.text = '$n';
    });
  }

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: Field('Receipt prefix', widget.prefix)),
        const SizedBox(width: 12),
        Expanded(child: Field('Next receipt number', _next, number: true)),
        const SizedBox(width: 12),
        OutlinedButton(
          onPressed: () async {
            final n = int.tryParse(_next.text.trim());
            if (n == null || n < 1) {
              toast(context, 'Enter a valid number.', error: true);
              return;
            }
            await widget.db.setNextReceiptNumber(n);
            if (mounted) toast(context, 'Next receipt will be ${widget.prefix.text}${n.toString().padLeft(4, '0')}. Remember to Save Changes for the prefix.');
          },
          child: const Text('Set'),
        ),
      ]);
}

class _PasswordForm extends StatefulWidget {
  const _PasswordForm();
  @override
  State<_PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends State<_PasswordForm> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _new2 = TextEditingController();
  @override
  Widget build(BuildContext context) => Column(children: [
        Field('Current password', _old, obscure: true),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Field('New password', _new, obscure: true)),
          const SizedBox(width: 12),
          Expanded(child: Field('Repeat new password', _new2, obscure: true)),
        ]),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: () async {
              if (_new.text.length < 4) {
                toast(context, 'New password must be at least 4 characters.', error: true);
                return;
              }
              if (_new.text != _new2.text) {
                toast(context, 'Passwords do not match.', error: true);
                return;
              }
              final ok = await AppDb.instance.changePassword(AppNav.instance.user, _old.text, _new.text);
              if (!context.mounted) return;
              toast(context, ok ? 'Password changed.' : 'Current password is wrong.', error: !ok);
              if (ok) {
                _old.clear();
                _new.clear();
                _new2.clear();
              }
            },
            child: const Text('Change password'),
          ),
        ),
      ]);
}
