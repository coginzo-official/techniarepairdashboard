import 'package:flutter/material.dart';

import '../db/app_db.dart';
import '../models/models.dart';
import '../services/print_service.dart';
import '../widgets/common.dart';

class ReceiptsScreen extends StatefulWidget {
  const ReceiptsScreen({super.key});
  @override
  State<ReceiptsScreen> createState() => _ReceiptsScreenState();
}

class _ReceiptsScreenState extends State<ReceiptsScreen> {
  final _q = TextEditingController();
  String? _type;
  List<ReceiptRecord> _rows = [];

  @override
  void initState() {
    super.initState();
    final nav = AppNav.instance;
    if (nav.receiptQuery != null) {
      _q.text = nav.receiptQuery!;
      nav.receiptQuery = null;
    }
    _load();
  }

  Future<void> _load() async {
    final r = await AppDb.instance.listReceipts(type: _type, query: _q.text);
    if (mounted) setState(() => _rows = r);
  }

  static String _typeName(String t) => switch (t) {
        'maintenance' => 'Maintenance Invoice',
        'invoice' => 'Final Invoice (A4)',
        _ => 'Cashier',
      };

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const PageHeader('Receipt Management',
          subtitle: 'Preview, reprint or export any receipt that was ever generated'),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _q,
            onChanged: (_) => _load(),
            decoration: const InputDecoration(
                hintText: 'Search receipt no, job ID, customer, phone',
                prefixIcon: Icon(Icons.search)),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 220,
          child: DropdownButtonFormField<String?>(
            value: _type,
            decoration: const InputDecoration(labelText: 'Type'),
            items: const [
              DropdownMenuItem(value: null, child: Text('All')),
              DropdownMenuItem(value: 'maintenance', child: Text('Maintenance (A4)')),
              DropdownMenuItem(value: 'cashier', child: Text('Cashier')),
              DropdownMenuItem(value: 'invoice', child: Text('Final Invoice')),
            ],
            onChanged: (v) {
              _type = v;
              _load();
            },
          ),
        ),
      ]),
      const SizedBox(height: 12),
      Expanded(
        child: Card(
          child: _rows.isEmpty
              ? const Center(child: Text('No receipts'))
              : ListView.separated(
                  itemCount: _rows.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final r = _rows[i];
                    return ListTile(
                      leading: Icon(
                          r.type == 'cashier' ? Icons.receipt : Icons.description_outlined,
                          color: kBlue),
                      title: Text('${r.receiptNo}  •  ${_typeName(r.type)}'),
                      subtitle: Text(
                          '${r.jobNo}  •  ${r.customerName} (${r.customerPhone})  •  ${dateTimeFmt.format(r.createdAt)}  •  printed ${r.printCount}×'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                            tooltip: 'Preview',
                            icon: const Icon(Icons.visibility),
                            onPressed: () async {
                              final doc = await ReceiptDoc.fromRecord(r);
                              if (doc != null && mounted) await showReceiptPreview(context, doc);
                            }),
                        IconButton(
                            tooltip: 'Reprint',
                            icon: const Icon(Icons.print),
                            onPressed: () async {
                              final doc = await ReceiptDoc.fromRecord(r);
                              if (doc == null) return;
                              await PrintService.print(doc);
                              await _load();
                            }),
                        IconButton(
                            tooltip: 'Export PDF',
                            icon: const Icon(Icons.picture_as_pdf),
                            onPressed: () async {
                              final doc = await ReceiptDoc.fromRecord(r);
                              if (doc == null) return;
                              final path = await PrintService.exportPdf(doc);
                              if (path != null && mounted) toast(context, 'Saved: $path');
                            }),
                      ]),
                    );
                  },
                ),
        ),
      ),
    ]);
  }
}
