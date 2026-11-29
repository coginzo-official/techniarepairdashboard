import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../db/app_db.dart';
import '../widgets/common.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final db = AppDb.instance;
    return FutureBuilder<DashboardStats>(
      future: db.dashboard(),
      builder: (_, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final s = snap.data!;
        return SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const PageHeader('Dashboard', subtitle: 'Overview of your repair shop'),
            Row(children: [
              Expanded(child: Stat('Total Jobs', '${s.total}', Icons.assignment, kBlue)),
              const SizedBox(width: 14),
              Expanded(
                  child: Stat('Completed', '${s.completed}', Icons.check_circle,
                      const Color(0xFF2E7D32), sub: 'Ready + Delivered')),
              const SizedBox(width: 14),
              Expanded(
                  child: Stat('Pending', '${s.pending}', Icons.timelapse,
                      const Color(0xFFEF6C00))),
              const SizedBox(width: 14),
              Expanded(
                  child: Stat('Revenue (this month)', db.money(s.revenueMonth),
                      Icons.account_balance_wallet, const Color(0xFF6A1B9A))),
            ]),
            const SizedBox(height: 18),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 360,
                child: Panel(
                  title: 'Repair Status',
                  child: _Donut(s),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Panel(
                  title: 'Recent Jobs',
                  trailing: TextButton(
                      onPressed: () => AppNav.instance.go(kScrStatus),
                      child: const Text('View All')),
                  child: s.recent.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('No repair jobs yet. Click "New Repair" to start.'))
                      : Table(
                          columnWidths: const {
                            0: FlexColumnWidth(1.4),
                            1: FlexColumnWidth(1.6),
                            2: FlexColumnWidth(1.6),
                            3: FlexColumnWidth(1.2),
                            4: FlexColumnWidth(1.1),
                            5: FlexColumnWidth(1.1),
                            6: FlexColumnWidth(1.1),
                          },
                          children: [
                            TableRow(
                                children: [
                              for (final h in ['Job ID', 'Customer', 'Device', 'Status', 'Total', 'Balance', 'Received'])
                                Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    child: Text(h,
                                        style: TextStyle(
                                            color: Colors.grey.shade600,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12)))
                            ]),
                            for (final r in s.recent)
                              TableRow(children: [
                                _cell(Text(r.job.jobNo)),
                                _cell(Text(r.customerName, overflow: TextOverflow.ellipsis)),
                                _cell(Text(r.job.deviceTitle, overflow: TextOverflow.ellipsis)),
                                _cell(Align(
                                    alignment: Alignment.centerLeft,
                                    child: StatusChip(r.job.status))),
                                _cell(Text(db.money(r.job.total))),
                                _cell(Text(db.money(r.balance < 0 ? 0 : r.balance),
                                    style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: r.balance > 0.009
                                            ? Colors.red.shade700
                                            : Colors.green.shade700))),
                                _cell(Text(dateFmt.format(r.job.receivedAt))),
                              ]),
                          ],
                        ),
                ),
              ),
            ]),
          ]),
        );
      },
    );
  }

  static Widget _cell(Widget w) =>
      Padding(padding: const EdgeInsets.symmetric(vertical: 9), child: w);
}

class _Donut extends StatelessWidget {
  final DashboardStats s;
  const _Donut(this.s);
  @override
  Widget build(BuildContext context) {
    return Row(children: [
      SizedBox(
        width: 140,
        height: 140,
        child: CustomPaint(
          painter: _DonutPainter(s.byStatus, s.total),
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${s.total}',
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
              Text('Total', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
            ]),
          ),
        ),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(children: [
          for (final e in s.byStatus.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                        color: StatusChip.colorOf(e.key), shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Expanded(child: Text(e.key, style: const TextStyle(fontSize: 12.5))),
                Text('${e.value}', style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
        ]),
      ),
    ]);
  }
}

class _DonutPainter extends CustomPainter {
  final Map<String, int> data;
  final int total;
  _DonutPainter(this.data, this.total);
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final stroke = 20.0;
    final r = rect.deflate(stroke / 2);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = Colors.grey.shade200;
    canvas.drawArc(r, 0, math.pi * 2, false, base);
    if (total == 0) return;
    var start = -math.pi / 2;
    for (final e in data.entries) {
      if (e.value == 0) continue;
      final sweep = math.pi * 2 * e.value / total;
      canvas.drawArc(
          r,
          start,
          sweep,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..color = StatusChip.colorOf(e.key));
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => true;
}
