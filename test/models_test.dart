import 'package:flutter_test/flutter_test.dart';
import 'package:technia/models/models.dart';

void main() {
  Job job({double repair = 0, double parts = 0, double disc = 0, double tax = 0}) => Job(
        jobNo: 'SR-2026-0001',
        receiptNo: 'RCP-0001',
        customerId: 1,
        deviceType: 'Mobile',
        brand: 'Apple',
        model: 'iPhone 15',
        problem: 'Screen',
        receivedAt: DateTime(2026, 11, 9),
        repairCharge: repair,
        partsCharge: parts,
        discount: disc,
        taxRate: tax,
      );

  test('totals: subtotal, discount, tax', () {
    final j = job(repair: 500, parts: 8500, disc: 0, tax: 18);
    expect(j.subtotal, 9000);
    expect(j.taxAmount, 1620);
    expect(j.total, 10620);
  });

  test('discount is applied before tax', () {
    final j = job(repair: 1000, parts: 0, disc: 200, tax: 10);
    expect(j.total, 880);
  });

  test('balance = total - payments', () {
    final j = job(repair: 1000);
    final d = JobDetail(
        j,
        Customer(code: 'C-1', name: 'A', phone: '1'),
        [
          Payment(jobId: 1, billNo: 'B1', amount: 300, method: 'Cash'),
          Payment(jobId: 1, billNo: 'B2', amount: 200.5, method: 'UPI'),
        ]);
    expect(d.paid, 500.5);
    expect(d.balance, 499.5);
  });
}
