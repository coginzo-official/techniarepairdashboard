import 'package:flutter/material.dart';

import '../db/app_db.dart';
import '../models/models.dart';
import '../services/email_service.dart';
import '../services/whatsapp_service.dart';
import '../widgets/ready_whatsapp.dart';
import '../widgets/common.dart';
import '../widgets/ready_mail.dart';
import '../widgets/return_dialog.dart';

class StatusScreen extends StatefulWidget {
  const StatusScreen({super.key});
  @override
  State<StatusScreen> createState() => _StatusScreenState();
}

class _StatusScreenState extends State<StatusScreen> {
  final _q = TextEditingController();
  String? _filter;
  List<JobRow> _rows = [];
  Map<String, int> _counts = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = AppDb.instance;
    final rows = await db.listJobs(status: _filter, query: _q.text);
    final stats = await db.dashboard();
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _counts = stats.byStatus;
    });
  }

  Future<void> _change(JobRow r, String status) async {
    final db = AppDb.instance;
    if (status == 'Returned') {
      final d = await db.jobDetail(r.job.id!);
      if (d == null || !mounted) return;
      if (await returnDeviceDialog(context, d)) await _load();
      return;
    }
    if (status == 'Delivered') {
      final d = await db.jobDetail(r.job.id!);
      if (d != null && d.balance > 0.009) {
        final go = await confirm(context, 'Balance pending',
            'This job has an unpaid balance of ${db.money(d.balance)}. Deliver anyway?');
        if (!go) return;
      }
    }
    await db.updateStatus(r.job.id!, status);
    await _load();
    if (!mounted) return;
    toast(context, '${r.job.jobNo} → $status');
    // Automatic "delivered" email (only if enabled and the customer agreed)
    if (status == 'Delivered' && r.job.status != 'Delivered') {
      EmailService.autoFinal(r.job.id!, 'delivered').then((res) {
        if (res != null && mounted) toast(context, res.message, error: !res.ok);
      });
    }
    // WhatsApp message: ready for delivery / delivered
    if (status == 'Ready' &&
        r.job.status != 'Ready' &&
        WhatsAppService.enabled &&
        db.flag('wa_auto_ready')) {
      final dw = await db.jobDetail(r.job.id!);
      if (dw != null && mounted) await sendReadyWhatsApp(context, dw);
    }
    if (status == 'Delivered' && r.job.status != 'Delivered') {
      WhatsAppService.auto(context, r.job.id!, 'delivered');
    }
    // Offer an email when ready (with consent only)
    if (status == 'Ready') {
      final d = await db.jobDetail(r.job.id!);
      if (d != null && EmailService.canEmail(d.customer) && EmailService.configured) {
        final send = await confirm(context, 'Notify customer?',
            'Email ${d.customer.name} that the device is ready?');
        if (send) {
          if (mounted) await sendReadyEmail(context, d);
        }
      } else if (d != null && db.flag('email_enabled') && mounted) {
        // Email is on in Settings but this customer can't be emailed: say why.
        final why = EmailService.unavailableReason(d.customer);
        if (why != null) toast(context, 'Ready email not offered. $why');
      }
    }
  }

  Future<void> _history(JobRow r) async {
    final h = await AppDb.instance.historyOf(r.job.id!);
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${r.job.jobNo} – timeline'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final e in h)
              ListTile(
                dense: true,
                leading: Icon(Icons.circle, size: 12, color: StatusChip.colorOf(e['status'] as String)),
                title: Text(e['status'] as String),
                subtitle: Text(dateTimeFmt.format(DateTime.parse(e['at'] as String))),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final db = AppDb.instance;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const PageHeader('Repair Status', subtitle: 'Track every job from received to delivered'),
      SizedBox(
        height: 44,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
                label: Text('All (${_counts.values.fold<int>(0, (a, b) => a + b)})'),
                selected: _filter == null,
                onSelected: (_) {
                  _filter = null;
                  _load();
                }),
          ),
          for (final s in kStatuses)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                  label: Text('$s (${_counts[s] ?? 0})'),
                  selected: _filter == s,
                  onSelected: (_) {
                    _filter = s;
                    _load();
                  }),
            ),
        ]),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _q,
        onChanged: (_) => _load(),
        decoration: const InputDecoration(
            hintText: 'Search job ID, receipt, customer, phone, device, IMEI',
            prefixIcon: Icon(Icons.search)),
      ),
      const SizedBox(height: 12),
      Expanded(
        child: Card(
          child: _rows.isEmpty
              ? const Center(child: Text('No jobs found'))
              : ListView.separated(
                  itemCount: _rows.length + 1,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    if (i == 0) return _headerRow();
                    final r = _rows[i - 1];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      child: Row(children: [
                        Expanded(flex: 2, child: Text(r.job.jobNo, style: const TextStyle(fontWeight: FontWeight.w600))),
                        Expanded(flex: 3, child: Text('${r.customerName}\n${r.customerPhone}', style: const TextStyle(fontSize: 12.5))),
                        Expanded(flex: 3, child: Text('${r.job.deviceTitle}\n${r.job.problem}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5))),
                        Expanded(flex: 2, child: Text(r.job.expectedAt == null ? '-' : dateFmt.format(r.job.expectedAt!))),
                        Expanded(flex: 2, child: Text(db.money(r.job.total))),
                        Expanded(
                            flex: 2,
                            child: Text(db.money(r.balance < 0 ? 0 : r.balance),
                                style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: r.balance > 0.009 ? Colors.red.shade700 : Colors.green.shade700))),
                        Expanded(
                          flex: 3,
                          child: Row(children: [
                            PopupMenuButton<String>(
                              tooltip: 'Change status',
                              onSelected: (s) => _change(r, s),
                              itemBuilder: (_) => [
                                for (final s in kStatuses)
                                  PopupMenuItem(
                                      value: s,
                                      child: Text(s == 'Returned' ? 'Returned (unrepairable)' : s)),
                              ],
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                StatusChip(r.job.status),
                                const Icon(Icons.arrow_drop_down, size: 18),
                              ]),
                            ),
                          ]),
                        ),
                        IconButton(
                            tooltip: 'Timeline',
                            onPressed: () => _history(r),
                            icon: const Icon(Icons.timeline, size: 20)),
                        TextButton(
                            onPressed: () => AppNav.instance.go(kScrPayments, jobId: r.job.id),
                            child: const Text('Open')),
                        IconButton(
                            tooltip: 'Delete job',
                            icon: Icon(Icons.delete_outline, size: 20, color: Colors.red.shade700),
                            onPressed: () async {
                              final ok = await confirm(context, 'Delete job?',
                                  'Delete ${r.job.jobNo} (${r.customerName}) together with its payments and receipts? This cannot be undone.');
                              if (!ok) return;
                              await db.deleteJob(r.job.id!);
                              await _load();
                              if (mounted) toast(context, '${r.job.jobNo} deleted.');
                            }),
                      ]),
                    );
                  },
                ),
        ),
      ),
    ]);
  }

  Widget _headerRow() => Container(
        color: Colors.grey.shade100,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          for (final (f, t) in [
            (2, 'Job ID'),
            (3, 'Customer'),
            (3, 'Device / Problem'),
            (2, 'Expected'),
            (2, 'Total'),
            (2, 'Balance'),
            (3, 'Status'),
          ])
            Expanded(
                flex: f,
                child: Text(t, style: TextStyle(fontWeight: FontWeight.w700, color: Colors.grey.shade700, fontSize: 12))),
          const SizedBox(width: 160),
        ]),
      );
}
