import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db/app_db.dart';
import '../models/models.dart';
import '../services/print_service.dart';
import '../services/email_service.dart';
import '../widgets/common.dart';

class NewRepairScreen extends StatefulWidget {
  const NewRepairScreen({super.key});
  @override
  State<NewRepairScreen> createState() => _NewRepairScreenState();
}

class _NewRepairScreenState extends State<NewRepairScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _addr = TextEditingController();
  final _type = TextEditingController(text: 'Mobile');
  final _brand = TextEditingController();
  final _model = TextEditingController();
  final _imei = TextEditingController();
  final _acc = TextEditingController();
  final _problem = TextEditingController();
  final _estimate = TextEditingController();
  final _advance = TextEditingController();
  String _advMethod = 'Cash';
  DateTime? _expected = DateTime.now().add(const Duration(days: 3));
  bool _consent = false;
  bool _saving = false;
  Customer? _existing;
  JobDetail? _created;

  // Keyboard flow: Enter on phone, name, device type, brand, problem, then Enter
  // on Save & Print. Every other field is optional and is filled with the mouse.
  final _phoneF = FocusNode();
  final _nameF = FocusNode();
  final _typeF = FocusNode();
  final _brandF = FocusNode();
  final _problemF = FocusNode();
  final _saveF = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _phoneF.requestFocus();
    });
  }

  @override
  void dispose() {
    for (final f in [_phoneF, _nameF, _typeF, _brandF, _problemF, _saveF]) {
      f.dispose();
    }
    super.dispose();
  }

  /// Enter pressed on a required field: go to [next] only if it is filled.
  void _goNext(TextEditingController c, FocusNode next) {
    if (c.text.trim().isEmpty) {
      _form.currentState?.validate();
      return;
    }
    next.requestFocus();
  }

  /// Enter in the (multi-line) problem box goes to Save & Print instead of
  /// adding a new line. Shift+Enter still adds a new line.
  KeyEventResult _problemKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if ((k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _goNext(_problem, _saveF);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _typeKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      _brandF.requestFocus();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      final i = _types.indexOf(_type.text);
      final n = (i + (k == LogicalKeyboardKey.arrowDown ? 1 : -1)) % _types.length;
      setState(() => _type.text = _types[n < 0 ? _types.length - 1 : n]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static const _types = ['Mobile', 'Laptop', 'Tablet', 'Desktop', 'Printer', 'TV', 'Console', 'Other'];

  Future<void> _lookup() async {
    final ph = _phone.text.trim();
    if (ph.length < 5) return;
    final c = await AppDb.instance.customerByPhone(ph);
    if (!mounted) return;
    setState(() => _existing = c);
    if (c != null) {
      if (_name.text.trim().isEmpty) _name.text = c.name;
      if (_email.text.trim().isEmpty) _email.text = c.email;
      if (_addr.text.trim().isEmpty) _addr.text = c.address;
      _consent = c.emailConsent;
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        initialDate: _expected ?? now,
        firstDate: now.subtract(const Duration(days: 1)),
        lastDate: now.add(const Duration(days: 365)));
    if (d == null) return;
    final t = await showTimePicker(
        context: context, initialTime: const TimeOfDay(hour: 18, minute: 0));
    setState(() => _expected =
        DateTime(d.year, d.month, d.day, t?.hour ?? 18, t?.minute ?? 0));
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_consent && _email.text.trim().isEmpty) {
      toast(context, 'Enter the customer email address, or untick email consent.', error: true);
      return;
    }
    if (_email.text.trim().isNotEmpty && !isValidGmail(_email.text)) {
      toast(context, 'Email must be like name@gmail.com (no commas or symbols).', error: true);
      return;
    }
    final adv = parseNum(_advance.text);
    final est = parseNum(_estimate.text);
    if (adv > 0 && est > 0 && adv > est) {
      toast(context, 'Advance cannot be more than the estimate.', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final d = await AppDb.instance.createJob(
        customerName: _name.text,
        phone: _phone.text,
        email: cleanEmail(_email.text),
        address: _addr.text,
        deviceType: _type.text,
        brand: _brand.text,
        model: _model.text,
        imei: _imei.text,
        accessories: _acc.text,
        problem: _problem.text,
        expectedAt: _expected,
        estimate: est,
        advance: adv,
        advanceMethod: _advMethod,
        emailConsent: _consent,
      );
      if (!mounted) return;
      setState(() => _created = d);
      toast(context, 'Job ${d.job.jobNo} saved. Receipt ${d.job.receiptNo}.');
      try {
        final rec = await AppDb.instance.maintenanceReceiptOf(d.job.id!);
        final doc = rec == null ? null : await ReceiptDoc.fromRecord(rec);
        if (doc != null) await PrintService.print(doc);
        if (AppDb.instance.flag('sticker_auto') && mounted) {
          await PrintService.printSticker(context, d);
        }
      } catch (e) {
        if (mounted) toast(context, 'Saved, but printing failed: $e', error: true);
      }
    } catch (e) {
      toast(context, 'Could not save: $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _reset() {
    for (final c in [_name, _phone, _email, _addr, _brand, _model, _imei, _acc, _problem, _estimate, _advance]) {
      c.clear();
    }
    setState(() {
      _created = null;
      _existing = null;
      _consent = false;
      _expected = DateTime.now().add(const Duration(days: 3));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _phoneF.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_created != null) return _success(_created!);
    return SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const PageHeader('New Repair Job',
              subtitle: 'Phone, name, device type, brand, problem - press Enter on each, then Enter again to print. Other fields are optional.'),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Panel(
                title: 'Customer',
                child: Column(children: [
                  Field('Phone', _phone,
                      focusNode: _phoneF,
                      phone: true,
                      required: true,
                      onSubmit: (_) => _goNext(_phone, _nameF),
                      onChanged: (_) => _lookup(),
                      suffix: _existing != null
                          ? const Tooltip(
                          message: 'Existing customer',
                          child: Icon(Icons.verified_user, color: Colors.green))
                          : null),
                  if (_existing != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text('Existing customer ${_existing!.code}',
                              style: const TextStyle(color: Colors.green, fontSize: 12))),
                    ),
                  const SizedBox(height: 12),
                  Field('Customer Name', _name,
                      focusNode: _nameF,
                      required: true,
                      onSubmit: (_) => _goNext(_name, _typeF)),
                  const SizedBox(height: 12),
                  Field('Email (optional, name@gmail.com)', _email, email: true),
                  const SizedBox(height: 12),
                  Field('Address (optional)', _addr),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _consent,
                    onChanged: (v) => setState(() => _consent = v ?? false),
                    title: const Text('Customer consents to email updates (needs email address)',
                        style: TextStyle(fontSize: 13)),
                  ),
                ]),
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Panel(
                title: 'Device',
                child: Column(children: [
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _typeKey,
                    child: DropdownButtonFormField<String>(
                      focusNode: _typeF,
                      value: _types.contains(_type.text) ? _type.text : 'Other',
                      decoration: const InputDecoration(labelText: 'Device Type *'),
                      items: [for (final t in _types) DropdownMenuItem(value: t, child: Text(t))],
                      onChanged: (v) => setState(() => _type.text = v ?? 'Other'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                        child: Field('Brand', _brand,
                            focusNode: _brandF,
                            required: true,
                            onSubmit: (_) => _goNext(_brand, _problemF))),
                    const SizedBox(width: 12),
                    Expanded(child: Field('Model (optional)', _model)),
                  ]),
                  const SizedBox(height: 12),
                  Field('IMEI / Serial No', _imei),
                  const SizedBox(height: 12),
                  Field('Accessories (charger, case, SIM...)', _acc),
                ]),
              ),
            ),
          ]),
          const SizedBox(height: 18),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              flex: 3,
              child: Panel(
                title: 'Problem & Delivery',
                child: Column(children: [
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _problemKey,
                    child: Field('Reported problem', _problem,
                        maxLines: 3, focusNode: _problemF, required: true),
                  ),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: InkWell(
                        onTap: _pickDate,
                        child: InputDecorator(
                          decoration: const InputDecoration(
                              labelText: 'Expected delivery',
                              suffixIcon: Icon(Icons.calendar_today, size: 18)),
                          child: Text(_expected == null ? '-' : dateTimeFmt.format(_expected!)),
                        ),
                      ),
                    ),
                  ]),
                ]),
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              flex: 2,
              child: Panel(
                title: 'Estimate & Advance',
                child: Column(children: [
                  Field('Estimated cost (${AppDb.instance.setting('currency')})', _estimate, number: true),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: Field('Advance paid', _advance, number: true)),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 110,
                      child: DropdownButtonFormField<String>(
                        value: _advMethod,
                        decoration: const InputDecoration(labelText: 'Method'),
                        items: [for (final m in kPayMethods) DropdownMenuItem(value: m, child: Text(m))],
                        onChanged: (v) => setState(() => _advMethod = v ?? 'Cash'),
                      ),
                    ),
                  ]),
                ]),
              ),
            ),
          ]),
          const SizedBox(height: 18),
          Row(children: [
            FilledButton.icon(
              focusNode: _saveF,
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.print),
              label: Text(_saving ? 'Saving...' : 'Save & Print Receipt'),
            ),
            const SizedBox(width: 12),
            OutlinedButton(onPressed: _reset, child: const Text('Clear')),
          ]),
        ]),
      ),
    );
  }

  Widget _success(JobDetail d) {
    final db = AppDb.instance;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const PageHeader('Repair job created'),
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.check_circle, color: Colors.green, size: 36),
              const SizedBox(width: 12),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Job ID: ${d.job.jobNo}',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                Text('Receipt No: ${d.job.receiptNo}  •  ${d.customer.name}  •  ${d.customer.phone}'),
                Text('${d.job.deviceTitle}  •  ${d.job.problem}'),
                if (d.paid > 0) Text('Advance received: ${db.money(d.paid)}'),
              ]),
            ]),
            const SizedBox(height: 18),
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.icon(
                icon: const Icon(Icons.print),
                label: const Text('Print Maintenance Invoice'),
                onPressed: () async {
                  final rec = await db.maintenanceReceiptOf(d.job.id!);
                  final doc = await ReceiptDoc.fromRecord(rec!);
                  if (doc != null) await PrintService.print(doc);
                },
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.label),
                label: const Text('Print Sticker'),
                onPressed: () => PrintService.printSticker(context, d),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.visibility),
                label: const Text('Preview'),
                onPressed: () async {
                  final rec = await db.maintenanceReceiptOf(d.job.id!);
                  final doc = await ReceiptDoc.fromRecord(rec!);
                  if (doc != null && mounted) await showReceiptPreview(context, doc);
                },
              ),
              if (d.paid > 0)
                OutlinedButton.icon(
                  icon: const Icon(Icons.receipt),
                  label: const Text('Print Advance Cashier Receipt'),
                  onPressed: () async {
                    final recs = await db.listReceiptsForJob(d.job.id!, 'cashier');
                    if (recs.isEmpty) return;
                    final doc = await ReceiptDoc.fromRecord(recs.last);
                    if (doc != null) await PrintService.print(doc);
                  },
                ),
              if (EmailService.canEmail(d.customer))
                OutlinedButton.icon(
                  icon: const Icon(Icons.email),
                  label: const Text('Email receipt'),
                  onPressed: () async {
                    final r = await EmailService.notify(d, 'received');
                    if (mounted) toast(context, r.message, error: !r.ok);
                  },
                ),
              OutlinedButton.icon(
                icon: const Icon(Icons.payments),
                label: const Text('Go to Payments'),
                onPressed: () => AppNav.instance.go(kScrPayments, jobId: d.job.id),
              ),
              TextButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('New Repair'),
                onPressed: _reset,
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}