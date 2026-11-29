import 'package:flutter/material.dart';

import '../db/app_db.dart';
import '../models/models.dart';
import '../services/print_service.dart';
import '../services/email_service.dart';
import '../services/whatsapp_service.dart';
import '../widgets/common.dart';
import '../widgets/ready_mail.dart';
import '../widgets/return_dialog.dart';

class PaymentsScreen extends StatefulWidget {
  const PaymentsScreen({super.key});
  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  final _search = TextEditingController();
  final _repair = TextEditingController();
  final _parts = TextEditingController();
  final _disc = TextEditingController();
  final _tax = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _method = 'Cash';
  // Enter moves to the next box: Repair > Parts > Discount > Tax > Amount > Note,
  // then Enter on Note records the payment and prints the cashier receipt.
  final _repairF = FocusNode();
  final _partsF = FocusNode();
  final _discF = FocusNode();
  final _taxF = FocusNode();
  final _amountF = FocusNode();
  final _noteF = FocusNode();
  bool _paying = false; // guards against double Enter while saving/printing
  bool _amountEdited = false; // true once the user types in the Amount box
  JobDetail? _d;
  List<JobRow> _matches = [];

  AppDb get db => AppDb.instance;

  @override
  void dispose() {
    for (final f in [_repairF, _partsF, _discF, _taxF, _amountF, _noteF]) {
      f.dispose();
    }
    super.dispose();
  }

  /// Enter on the last box: record the payment and print in one go.
  Future<void> _payAndPrint() async {
    if (_paying || _d == null) return;
    _paying = true;
    try {
      await _pay();
    } finally {
      _paying = false;
    }
  }

  @override
  void initState() {
    super.initState();
    final id = AppNav.instance.focusJobId;
    if (id != null) {
      _open(id);
    } else {
      _find();
    }
  }

  Future<void> _find() async {
    final r = await db.listJobs(query: _search.text, limit: 30);
    if (mounted) setState(() => _matches = r);
  }

  Future<void> _open(int id) async {
    final d = await db.jobDetail(id);
    if (!mounted || d == null) return;
    setState(() {
      _d = d;
      _repair.text = _fmt(d.job.repairCharge);
      _parts.text = _fmt(d.job.partsCharge);
      _disc.text = _fmt(d.job.discount);
      _tax.text = d.job.taxRate == 0 ? '' : d.job.taxRate.toString();
      _amount.text = d.balance > 0 ? d.balance.toStringAsFixed(2) : '';
      _amountEdited = false;
    });
  }

  /// While the user has not typed an amount, keep the Amount box equal to the
  /// live balance (so editing the price updates the suggested payment).
  void _syncAmount() {
    if (_amountEdited || _d == null) return;
    final b = round2(_liveJob.total - _d!.paid);
    _amount.text = b > 0 ? b.toStringAsFixed(2) : '';
  }

  String _fmt(double v) => v == 0 ? '' : v.toString();

  // live preview of totals from the editor fields
  Job get _liveJob => _d!.job.copyWith(
      repairCharge: parseNum(_repair.text),
      partsCharge: parseNum(_parts.text),
      discount: parseNum(_disc.text),
      taxRate: parseNum(_tax.text));

  Future<bool> _saveCharges({bool quiet = false}) async {
    final j = _liveJob;
    if (j.discount > j.subtotal) {
      toast(context, 'Discount cannot exceed the subtotal.', error: true);
      return false;
    }
    final keepAmount = _amountEdited ? _amount.text : null; // don't lose a typed amount
    await db.updateCharges(_d!.job.id!,
        repair: j.repairCharge, parts: j.partsCharge, discount: j.discount, taxRate: j.taxRate);
    await _open(_d!.job.id!);
    if (keepAmount != null) {
      _amount.text = keepAmount;
      _amountEdited = true;
    }
    if (!quiet && mounted) toast(context, 'Charges saved.');
    return true;
  }

  /// "Save & send email" / "Cancel" step for the bill email. Nothing is saved
  /// unless the user confirms.
  Future<bool> _confirmSaveAndSend(
      {required Job live, required double paidAfter, double? thisPayment}) async {
    final d = _d!;
    final bal = round2(live.total - paidAfter);
    Widget row(String k, String v, {bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(k)),
            Text(v, style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
          ]),
        );
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save and send bill by email?'),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${d.customer.name}  •  ${d.customer.email}\n${d.job.jobNo}  •  ${d.job.deviceTitle}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            row('Total price', db.money(live.total), bold: true),
            if (thisPayment != null) row('This payment', db.money(thisPayment)),
            row('Paid', db.money(paidAfter)),
            row('Balance', db.money(bal < 0 ? 0 : bal), bold: true),
            const SizedBox(height: 10),
            Text(
                'Save: the price${thisPayment != null ? ' and payment are' : ' is'} stored and updated everywhere '
                '(Dashboard, Repair Status, Receipts, Customers) and the email is sent with the bill attached.',
                style: TextStyle(color: Colors.grey.shade700, fontSize: 12.5)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save & send email')),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _pay() async {
    final d0 = _d!;
    final live = _liveJob;
    final amt = parseNum(_amount.text);
    if (live.discount > live.subtotal) {
      toast(context, 'Discount cannot exceed the subtotal.', error: true);
      return;
    }
    if (amt <= 0) {
      toast(context, 'Enter a payment amount.', error: true);
      return;
    }
    final bal = round2(live.total - d0.paid);
    if (amt > bal + 0.009) {
      toast(context, 'Amount exceeds the balance (${db.money(bal)}).', error: true);
      return;
    }
    // A 'ready' email is waiting for this bill: ask Save & send / Cancel first.
    if (AppNav.instance.pendingReadyEmailJobId == d0.job.id) {
      final go = await _confirmSaveAndSend(
          live: live, paidAfter: round2(d0.paid + amt), thisPayment: amt);
      if (!go) return;
    }
    final pay = await db.saveChargesAndPay(d0.job.id!,
        repair: live.repairCharge,
        parts: live.partsCharge,
        discount: live.discount,
        taxRate: live.taxRate,
        amount: amt,
        method: _method,
        kind: (amt >= bal - 0.009) ? 'final' : 'payment',
        note: _note.text.trim());
    _note.clear();
    await _open(_d!.job.id!);
    if (!mounted) return;
    toast(context, 'Payment ${pay.billNo} recorded.');
    // A 'ready' email was waiting for this bill: send it now with the bill attached.
    final nav = AppNav.instance;
    if (nav.pendingReadyEmailJobId == _d!.job.id) {
      nav.pendingReadyEmailJobId = null;
      setState(() {});
      EmailService.notify(_d!, 'ready', attachBill: true, billPayment: pay).then((r) {
        if (mounted) toast(context, r.message, error: !r.ok);
      });
    }
    // A 'ready' WhatsApp message was waiting for this bill: send it with the bill.
    if (nav.pendingReadyWaJobId == _d!.job.id) {
      nav.pendingReadyWaJobId = null;
      setState(() {});
      WhatsAppService.notify(_d!, 'ready', attachBill: true, billPayment: pay).then((r) {
        if (mounted) toast(context, r.message, error: !r.ok);
      });
    }
    final rec = (await db.listReceiptsForJob(_d!.job.id!, 'cashier'))
        .firstWhere((r) => r.paymentId == pay.id);
    final doc = await ReceiptDoc.fromRecord(rec);
    if (doc != null && mounted) await showReceiptPreview(context, doc);
  }

  /// Saves the price currently typed in the Charges box, then returns the fresh
  /// job. Used before any email so the email / bill show the same total that
  /// the dashboard and Repair Status list will show.
  Future<JobDetail?> _freshAfterSave() async {
    if (_d == null) return null;
    if (!await _saveCharges(quiet: true)) return null;
    return _d;
  }

  Future<void> _completeAndInvoice() async {
    if (!await _saveCharges(quiet: true)) return;
    final d = _d!;
    if (d.balance > 0.009) {
      final ok = await confirm(context, 'Balance pending',
          'Balance of ${db.money(d.balance)} is unpaid. Generate invoice anyway?');
      if (!ok) return;
    }
    if (d.job.status != 'Ready' && d.job.status != 'Delivered') {
      await db.updateStatus(d.job.id!, 'Ready');
      if (mounted) WhatsAppService.auto(context, d.job.id!, 'ready');
    }
    final inv = await db.ensureInvoice(d.job.id!);
    await _open(d.job.id!);
    final doc = await ReceiptDoc.fromRecord(inv);
    if (doc != null && mounted) await showReceiptPreview(context, doc);
  }

  Future<void> _deliver() async {
    final d = _d!;
    if (d.balance > 0.009) {
      final ok = await confirm(context, 'Balance pending',
          'Balance of ${db.money(d.balance)} is unpaid. Mark delivered anyway?');
      if (!ok) return;
    }
    await db.updateStatus(d.job.id!, 'Delivered');
    await _open(d.job.id!);
    if (mounted) toast(context, 'Marked as delivered.');
    if (mounted) WhatsAppService.auto(context, d.job.id!, 'delivered');
    final res = await EmailService.autoFinal(d.job.id!, 'delivered');
    if (res != null && mounted) toast(context, res.message, error: !res.ok);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const PageHeader('Payments & Billing',
            subtitle: 'Edit charges, record payments, print cashier receipts and invoices'),
        Panel(
          title: 'Find job',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: (_) => _find(),
                  onSubmitted: (_) async {
                    final j = await db.jobByNo(_search.text);
                    if (j != null) _open(j.id!);
                  },
                  decoration: const InputDecoration(
                      hintText: 'Job ID (e.g. SR-2026-0001), customer, phone, receipt',
                      prefixIcon: Icon(Icons.search)),
                ),
              ),
            ]),
            if (_matches.isNotEmpty && _d == null || _search.text.isNotEmpty)
              SizedBox(
                height: 150,
                child: ListView(children: [
                  for (final r in _matches)
                    ListTile(
                      dense: true,
                      title: Text('${r.job.jobNo}  •  ${r.customerName}  •  ${r.job.deviceTitle}'),
                      subtitle: Text('Balance ${db.money(r.balance)}'),
                      trailing: StatusChip(r.job.status),
                      onTap: () => _open(r.job.id!),
                    ),
                ]),
              ),
          ]),
        ),
        const SizedBox(height: 16),
        if (_d == null)
          const Panel(child: Text('Select a job to manage its billing.'))
        else
          _billing(_d!),
      ]),
    );
  }

  Widget _billing(JobDetail d) {
    final live = _liveJob;
    final paid = d.paid;
    final bal = round2(live.total - paid);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (AppNav.instance.pendingReadyWaJobId == d.job.id) ...[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: Colors.green.shade50,
              border: Border.all(color: Colors.green.shade300),
              borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Icon(Icons.chat, color: Colors.green.shade800),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                  '"Device ready" WhatsApp message for ${d.customer.name} is waiting for the bill. '
                  'Enter the payment below - the message is sent automatically with the bill.',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            TextButton(
              onPressed: () => setState(() => AppNav.instance.pendingReadyWaJobId = null),
              child: const Text('Cancel WhatsApp'),
            ),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      if (AppNav.instance.pendingReadyEmailJobId == d.job.id) ...[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: Colors.orange.shade50,
              border: Border.all(color: Colors.orange.shade300),
              borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Icon(Icons.mark_email_unread_outlined, color: Colors.orange.shade800),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                  '"Device ready" email for ${d.customer.name} is waiting for the bill. '
                      '${d.balance > 0.009 ? 'Enter the payment below - the email is sent automatically with the bill attached.' : 'Nothing is left to pay, so press "Send now (invoice)" to email the final invoice.'}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            TextButton(
              onPressed: () async {
                final lv = _liveJob;
                if (lv.discount > lv.subtotal) {
                  toast(context, 'Discount cannot exceed the subtotal.', error: true);
                  return;
                }
                if (!await _confirmSaveAndSend(live: lv, paidAfter: d.paid)) return;
                final fresh = await _freshAfterSave();
                if (fresh == null) return;
                AppNav.instance.pendingReadyEmailJobId = null;
                setState(() {});
                final r = await EmailService.notify(fresh, 'ready', attachBill: true);
                if (mounted) toast(context, r.message, error: !r.ok);
              },
              child: const Text('Send now (invoice)'),
            ),
            TextButton(
              onPressed: () => setState(() => AppNav.instance.pendingReadyEmailJobId = null),
              child: const Text('Cancel email'),
            ),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      Panel(
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${d.job.jobNo}  •  ${d.job.deviceTitle}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Text('${d.customer.name}  •  ${d.customer.phone}  •  Receipt ${d.job.receiptNo}'),
              Text('Problem: ${d.job.problem}',
                  style: TextStyle(color: Colors.grey.shade600)),
            ]),
          ),
          StatusChip(d.job.status),
        ]),
      ),
      const SizedBox(height: 16),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 5,
          child: Panel(
            title: 'Charges',
            child: Column(children: [
              Row(children: [
                Expanded(child: Field('Repair / labour charge', _repair,
                    number: true,
                    focusNode: _repairF,
                    textInputAction: TextInputAction.next,
                    onSubmit: (_) => _partsF.requestFocus(),
                    onChanged: (_) => setState(_syncAmount))),
                const SizedBox(width: 12),
                Expanded(child: Field('Parts charge', _parts,
                    number: true,
                    focusNode: _partsF,
                    textInputAction: TextInputAction.next,
                    onSubmit: (_) => _discF.requestFocus(),
                    onChanged: (_) => setState(_syncAmount))),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: Field('Discount', _disc,
                    number: true,
                    focusNode: _discF,
                    textInputAction: TextInputAction.next,
                    onSubmit: (_) => _taxF.requestFocus(),
                    onChanged: (_) => setState(_syncAmount))),
                const SizedBox(width: 12),
                Expanded(child: Field('Tax %', _tax,
                    number: true,
                    focusNode: _taxF,
                    textInputAction: TextInputAction.next,
                    onSubmit: (_) => _amountF.requestFocus(),
                    onChanged: (_) => setState(_syncAmount))),
              ]),
              const SizedBox(height: 14),
              _line('Subtotal', db.money(live.subtotal)),
              if (live.discount > 0) _line('Discount', '-${db.money(live.discount)}'),
              if (live.taxRate > 0) _line('Tax (${live.taxRate}%)', db.money(live.taxAmount)),
              const Divider(),
              _line('Total', db.money(live.total), big: true),
              _line('Paid so far', db.money(paid)),
              _line('Balance', db.money(bal < 0 ? 0 : bal), big: true, color: bal > 0 ? Colors.red.shade700 : Colors.green.shade700),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                    onPressed: _saveCharges,
                    icon: const Icon(Icons.save, size: 18),
                    label: const Text('Save charges')),
              ),
            ]),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 5,
          child: Column(children: [
            Panel(
              title: 'Record payment',
              child: Column(children: [
                Row(children: [
                  Expanded(child: Field('Amount (${db.setting('currency')})', _amount,
                      number: true,
                      focusNode: _amountF,
                      textInputAction: TextInputAction.next,
                      onSubmit: (_) => _noteF.requestFocus(),
                      onChanged: (_) => _amountEdited = true)),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 130,
                    child: DropdownButtonFormField<String>(
                      value: _method,
                      decoration: const InputDecoration(labelText: 'Method'),
                      items: [for (final m in kPayMethods) DropdownMenuItem(value: m, child: Text(m))],
                      onChanged: (v) => setState(() => _method = v ?? 'Cash'),
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
                Field('Note (optional)', _note,
                    focusNode: _noteF,
                    textInputAction: TextInputAction.done,
                    onSubmit: (_) => _payAndPrint()),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: FilledButton.icon(
                        onPressed: _payAndPrint,
                        icon: const Icon(Icons.payments),
                        label: const Text('Record & Print Cashier Receipt')),
                  ),
                ]),
              ]),
            ),
            const SizedBox(height: 16),
            Panel(
              title: 'Complete repair',
              child: Wrap(spacing: 10, runSpacing: 10, children: [
                FilledButton.icon(
                    onPressed: _completeAndInvoice,
                    icon: const Icon(Icons.task_alt),
                    label: const Text('Complete & Final Invoice')),
                OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.brown.shade700),
                    onPressed: (d.job.status == 'Delivered' || d.job.status == 'Returned')
                        ? null
                        : () async {
                      if (await returnDeviceDialog(context, d) && mounted) {
                        await _open(d.job.id!);
                      }
                    },
                    icon: const Icon(Icons.assignment_return),
                    label: const Text('Return Device (unrepairable)')),
                OutlinedButton.icon(
                    onPressed: (d.job.status == 'Delivered' || d.job.status == 'Returned') ? null : _deliver,
                    icon: const Icon(Icons.local_shipping),
                    label: const Text('Mark Delivered')),
                OutlinedButton.icon(
                    onPressed: () => PrintService.printSticker(context, d),
                    icon: const Icon(Icons.label),
                    label: const Text('Print Sticker')),
                OutlinedButton.icon(
                    onPressed: () async {
                      final rec = await db.maintenanceReceiptOf(d.job.id!);
                      final doc = rec == null ? null : await ReceiptDoc.fromRecord(rec);
                      if (doc != null && mounted) await showReceiptPreview(context, doc);
                    },
                    icon: const Icon(Icons.description),
                    label: const Text('Maintenance receipt')),
                if (EmailService.canEmail(d.customer))
                  OutlinedButton.icon(
                      onPressed: () async {
                        final fresh = await _freshAfterSave();
                        if (fresh == null || !mounted) return;
                        await sendReadyEmail(context, fresh, onPendingBill: () => setState(() {}));
                      },
                      icon: const Icon(Icons.email),
                      label: const Text('Email: ready')),
                OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.red.shade700),
                    onPressed: () async {
                      final ok = await confirm(context, 'Delete job?',
                          'Delete ${d.job.jobNo} with all its payments and receipts? This cannot be undone.');
                      if (!ok) return;
                      await db.deleteJob(d.job.id!);
                      if (!mounted) return;
                      setState(() => _d = null);
                      await _find();
                      if (mounted) toast(context, 'Job deleted.');
                    },
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete Job')),
              ]),
            ),
          ]),
        ),
      ]),
      const SizedBox(height: 16),
      Panel(
        title: 'Payment history',
        child: d.payments.isEmpty
            ? const Text('No payments yet')
            : Column(children: [
          for (final p in d.payments)
            ListTile(
              dense: true,
              leading: const Icon(Icons.receipt_long),
              title: Text('${p.billNo}  •  ${db.money(p.amount)}  •  ${p.method}'),
              subtitle: Text(
                  '${dateTimeFmt.format(p.paidAt)}  •  ${p.kind}${p.note.isEmpty ? '' : '  •  ${p.note}'}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                TextButton(
                  child: const Text('Reprint'),
                  onPressed: () async {
                    final rec = (await db.listReceiptsForJob(d.job.id!, 'cashier'))
                        .where((r) => r.paymentId == p.id);
                    if (rec.isEmpty) return;
                    final doc = await ReceiptDoc.fromRecord(rec.first);
                    if (doc != null && mounted) await showReceiptPreview(context, doc);
                  },
                ),
                IconButton(
                  tooltip: 'Delete payment',
                  icon: Icon(Icons.delete_outline, color: Colors.red.shade700),
                  onPressed: () async {
                    final ok = await confirm(context, 'Delete payment?',
                        'Delete ${p.billNo} (${db.money(p.amount)}) and its cashier receipt? The job balance will increase.');
                    if (!ok) return;
                    await db.deletePayment(p.id!);
                    await _open(d.job.id!);
                    if (mounted) toast(context, 'Payment deleted.');
                  },
                ),
              ]),
            ),
        ]),
      ),
    ]);
  }

  Widget _line(String k, String v, {bool big = false, Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: [
      Expanded(child: Text(k, style: TextStyle(fontSize: big ? 16 : 14, fontWeight: big ? FontWeight.w700 : null))),
      Text(v, style: TextStyle(fontSize: big ? 18 : 14, fontWeight: big ? FontWeight.w800 : FontWeight.w500, color: color)),
    ]),
  );
}