import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../db/app_db.dart';
import '../models/models.dart';
import '../services/email_service.dart';
import 'common.dart';

/// Dialog for returning a device that could not be repaired.
/// Returns true when the job was marked as Returned.
InputDecoration _dec(String label, {String? hint, String? prefix}) =>
    InputDecoration(
      labelText: label,
      hintText: hint,
      prefixText: prefix,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.fromLTRB(14, 18, 14, 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: Colors.grey.shade400)),
    );

Future<bool> returnDeviceDialog(BuildContext context, JobDetail d) async {
  final db = AppDb.instance;
  final cur = db.setting('currency').trim();
  final reason = TextEditingController();
  final fee = TextEditingController(text: '0');
  String method = 'Cash';
  const reasons = [
    'Cannot be repaired',
    'Parts not available',
    'Repair cost too high',
    'Customer declined repair',
  ];

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
      final f = double.tryParse(fee.text.trim()) ?? 0;
      final refund = round2(d.paid - f);
      final due = round2(f - d.paid);
      return AlertDialog(
        title: Text('Return device – ${d.job.jobNo}'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${d.job.deviceTitle} • ${d.customer.name}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('The device will be handed back unrepaired. Repair and parts charges are removed.',
                style: TextStyle(color: Colors.grey.shade700, fontSize: 12.5)),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final r in reasons)
                ActionChip(label: Text(r, style: const TextStyle(fontSize: 12)), onPressed: () => setS(() => reason.text = r)),
            ]),
            const SizedBox(height: 12),
            TextField(
              controller: reason,
              minLines: 2,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: _dec('Reason', hint: 'Why is the device being returned?'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: fee,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              onChanged: (_) => setS(() {}),
              decoration: _dec('Inspection / diagnostic fee',
                  hint: '0 = free', prefix: cur.isEmpty ? null : '$cur '),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                  color: Colors.grey.shade100, borderRadius: BorderRadius.circular(8)),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const Text('Already paid'),
                Text(db.money(d.paid), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
            if (refund > 0.009) ...[
              const SizedBox(height: 6),
              Text('Refund to customer: ${db.money(refund)}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: Colors.orange.shade800)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: method,
                decoration: const InputDecoration(labelText: 'Refund method'),
                items: [for (final m in kPayMethods) DropdownMenuItem(value: m, child: Text(m))],
                onChanged: (v) => setS(() => method = v ?? 'Cash'),
              ),
            ] else if (due > 0.009)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Customer still owes: ${db.money(due)}',
                    style: TextStyle(fontWeight: FontWeight.w700, color: Colors.red.shade700)),
              ),
          ])),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Return device')),
        ],
      );
    }),
  );

  if (ok != true) return false;
  final f = double.tryParse(fee.text.trim()) ?? 0;
  final refund = await db.returnUnrepaired(d.job.id!,
      reason: reason.text.trim(), inspectionFee: f < 0 ? 0 : f, refundMethod: method);
  if (context.mounted) {
    toast(context,
        '${d.job.jobNo} returned unrepaired.${refund > 0 ? ' Refund ${db.money(refund)} recorded.' : ''}');
  }
  // Automatic "returned" email (only if enabled and the customer agreed)
  final res = await EmailService.autoFinal(d.job.id!, 'returned', extra: {
    'reason': reason.text.trim().isEmpty ? 'Could not be repaired' : reason.text.trim(),
    'fee': db.money(f < 0 ? 0 : f),
    'refund': db.money(refund),
  });
  if (res != null && context.mounted) toast(context, res.message, error: !res.ok);
  return true;
}
