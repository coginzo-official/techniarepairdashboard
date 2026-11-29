import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/email_service.dart';
import 'common.dart';

/// Sends the "device is ready" email, first asking whether to attach the bill.
///  - Yes: the final invoice (PDF) is attached.
///  - No : nothing is attached; the email just mentions the bill details
///         (total, paid, balance due).
///  - Cancel: no email is sent.
Future<void> sendReadyEmail(BuildContext context, JobDetail d,
    {VoidCallback? onPendingBill}) async {
  // Tell the user right away if the email cannot be sent, instead of letting
  // them enter a whole payment first and failing afterwards.
  final why = EmailService.unavailableReason(d.customer);
  if (why != null) {
    toast(context, why, error: true);
    return;
  }
  final choice = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Attach the bill?'),
      content: SizedBox(
        width: 420,
        child: Text(
            'Attach the bill to the email for ${d.customer.name}?\n\n'
            'Yes: you go to Payments & Billing to enter the bill first. As soon as the bill is '
            'recorded, the email is sent with it attached.\n\n'
            'No: the email is sent now without a file and only mentions the bill details '
            '(total, paid and balance due). You are then taken to Receipts.'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No, just mention it')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes, attach bill')),
      ],
    ),
  );
  if (choice == null) return;
  if (choice) {
    // Enter the bill first - the email is sent from the Payments screen once
    // the bill (payment) has been recorded.
    final nav = AppNav.instance;
    nav.pendingReadyEmailJobId = d.job.id;
    if (nav.index == kScrPayments && onPendingBill != null) {
      // Already on the billing screen: just show the banner (keeps unsaved edits).
      onPendingBill();
    } else {
      nav.go(kScrPayments, jobId: d.job.id);
    }
    return;
  }
  final res = await EmailService.notify(d, 'ready', attachBill: false);
  if (context.mounted) toast(context, res.message, error: !res.ok);
  // "Just mention it": take the user to the Receipts section (filtered to this
  // job) so the bill can be opened / printed and handed over.
  if (context.mounted) {
    AppNav.instance.go(kScrReceipts, query: d.job.jobNo);
  }
}
