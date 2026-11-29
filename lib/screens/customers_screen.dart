import 'package:flutter/material.dart';

import '../db/app_db.dart';
import '../models/models.dart';
import '../widgets/common.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _q = TextEditingController();
  List<Customer> _list = [];
  Customer? _sel;
  List<JobRow> _jobs = [];

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    final r = await AppDb.instance.searchCustomers(_q.text);
    if (!mounted) return;
    setState(() => _list = r);
    if (_sel != null) {
      final still = r.where((c) => c.id == _sel!.id);
      if (still.isEmpty) setState(() => _sel = null);
    }
  }

  Future<void> _select(Customer c) async {
    final jobs = await AppDb.instance.listJobs(customerId: c.id);
    if (!mounted) return;
    setState(() {
      _sel = c;
      _jobs = jobs;
    });
  }

  Future<void> _edit([Customer? c]) async {
    final name = TextEditingController(text: c?.name ?? '');
    final phone = TextEditingController(text: c?.phone ?? '');
    final email = TextEditingController(text: c?.email ?? '');
    final addr = TextEditingController(text: c?.address ?? '');
    bool consent = c?.emailConsent ?? false;
    final key = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(c == null ? 'New Customer' : 'Edit Customer'),
          content: SizedBox(
            width: 420,
            child: Form(
              key: key,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Field('Name', name, required: true),
                const SizedBox(height: 10),
                Field('Phone', phone, phone: true, required: true),
                const SizedBox(height: 10),
                Field('Email', email, email: true),
                const SizedBox(height: 10),
                Field('Address', addr),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: consent,
                  onChanged: (v) => setD(() => consent = v ?? false),
                  title: const Text('Consents to email messages'),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
                onPressed: () {
                  if (key.currentState!.validate()) Navigator.pop(ctx, true);
                },
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final db = AppDb.instance;
    // avoid duplicate phone numbers
    final dup = await db.customerByPhone(phone.text);
    if (dup != null && dup.id != c?.id) {
      if (mounted) toast(context, 'Another customer already uses this phone number.', error: true);
      return;
    }
    final saved = await db.saveCustomer(Customer(
      id: c?.id,
      code: c?.code ?? '',
      name: name.text.trim(),
      phone: phone.text.trim(),
      email: cleanEmail(email.text),
      address: addr.text.trim(),
      emailConsent: consent,
      createdAt: c?.createdAt,
    ));
    await _search();
    await _select(saved);
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      PageHeader('Customer Management', subtitle: 'Search customers and view repair history',
          actions: [
            FilledButton.icon(
                onPressed: () => _edit(),
                icon: const Icon(Icons.person_add),
                label: const Text('New Customer')),
          ]),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _q,
            onChanged: (_) => _search(),
            decoration: const InputDecoration(
                hintText: 'Search by name, phone or customer ID',
                prefixIcon: Icon(Icons.search)),
          ),
        ),
      ]),
      const SizedBox(height: 14),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            flex: 4,
            child: Card(
              child: _list.isEmpty
                  ? const Center(child: Text('No customers found'))
                  : ListView.separated(
                      itemCount: _list.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final c = _list[i];
                        return ListTile(
                          selected: _sel?.id == c.id,
                          selectedTileColor: kBlue.withOpacity(0.08),
                          leading: CircleAvatar(
                              backgroundColor: kBlue.withOpacity(0.12),
                              child: Text(c.name.isEmpty ? '?' : c.name[0].toUpperCase())),
                          title: Text(c.name),
                          subtitle: Text('${c.phone}  •  ${c.code}'),
                          onTap: () => _select(c),
                        );
                      },
                    ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(flex: 6, child: _sel == null ? _placeholder() : _detail(_sel!)),
        ]),
      ),
    ]);
  }

  Widget _placeholder() => const Card(
      child: Center(child: Text('Select a customer to view details and repair history')));

  Widget _detail(Customer c) {
    final db = AppDb.instance;
    final totalPaid = _jobs.fold<double>(0, (s, r) => s + r.paid);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(
                radius: 28,
                backgroundColor: kBlue.withOpacity(0.12),
                child: Text(c.name[0].toUpperCase(),
                    style: const TextStyle(fontSize: 22, color: kBlue))),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                Text('${c.phone}${c.email.isEmpty ? '' : '  •  ${c.email}'}'),
                Text('Customer ID: ${c.code}  •  Total repairs: ${_jobs.length}  •  Total paid: ${db.money(totalPaid)}',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                if (c.address.isNotEmpty)
                  Text(c.address, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
              ]),
            ),
            OutlinedButton.icon(
                onPressed: () => _edit(c),
                icon: const Icon(Icons.edit, size: 16),
                label: const Text('Edit')),
            const SizedBox(width: 8),
            OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: Colors.red.shade700),
                onPressed: () async {
                  final n = _jobs.length;
                  final ok = await confirm(
                      context,
                      'Delete customer?',
                      n == 0
                          ? 'Delete ${c.name}? This cannot be undone.'
                          : 'Delete ${c.name} AND their $n repair job(s), payments and receipts? This cannot be undone.');
                  if (!ok) return;
                  await db.deleteCustomer(c.id!);
                  setState(() => _sel = null);
                  await _search();
                  if (mounted) toast(context, 'Customer deleted.');
                },
                icon: const Icon(Icons.delete_outline, size: 16),
                label: const Text('Delete')),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Email consent'),
            subtitle: const Text('Allow sending repair updates by email'),
            value: c.emailConsent,
            onChanged: (v) async {
              await db.setEmailConsent(c.id!, v);
              final updated = await db.customerById(c.id!);
              await _search();
              if (updated != null) await _select(updated);
            },
          ),
          const Divider(),
          const Text('Repair History', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Expanded(
            child: _jobs.isEmpty
                ? const Center(child: Text('No repairs yet'))
                : ListView.separated(
                    itemCount: _jobs.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final r = _jobs[i];
                      return ListTile(
                        dense: true,
                        title: Text('${r.job.jobNo}  •  ${r.job.deviceTitle}'),
                        subtitle: Text(
                            '${dateFmt.format(r.job.receivedAt)}  •  Total ${db.money(r.job.total)}  •  Balance ${db.money(r.balance)}'),
                        trailing: StatusChip(r.job.status),
                        onTap: () => AppNav.instance.go(kScrPayments, jobId: r.job.id),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
