import 'dart:convert';
import 'dart:ui' show Color;

double round2(num v) => (v * 100).roundToDouble() / 100;

/// Statuses the app's logic depends on. They can't be deleted or renamed
/// (their colour can be changed). Everything else is customisable in
/// Settings > Repair Statuses.
const Set<String> kCoreStatuses = {'Received', 'Repairing', 'Ready', 'Delivered', 'Returned'};
const String _kHead = 'Received';
const List<String> _kTail = ['Ready', 'Delivered', 'Returned'];

class StatusDef {
  final String name;
  final int color; // ARGB
  const StatusDef(this.name, this.color);
  bool get core => kCoreStatuses.contains(name);
  StatusDef copyWith({String? name, int? color}) =>
      StatusDef(name ?? this.name, color ?? this.color);
}

/// The ordered list of repair statuses (loaded from settings).
/// Order: Received, <middle steps - customisable>, Ready, Delivered, Returned.
class StatusConfig {
  StatusConfig._();
  static final StatusConfig instance = StatusConfig._();

  static const List<StatusDef> defaults = [
    StatusDef('Received', 0xFF1565C0),
    StatusDef('Inspection', 0xFF6A1B9A),
    StatusDef('Repairing', 0xFFEF6C00),
    StatusDef('Waiting Parts', 0xFFC62828),
    StatusDef('Testing', 0xFF00838F),
    StatusDef('Ready', 0xFF2E7D32),
    StatusDef('Delivered', 0xFF546E7A),
    StatusDef('Returned', 0xFF8D6E63),
  ];

  List<StatusDef> _all = defaults;
  List<StatusDef> get all => _all;
  List<String> get names => [for (final s in _all) s.name];

  Color colorOf(String name) {
    for (final s in _all) {
      if (s.name == name) return Color(s.color);
    }
    return const Color(0xFF9E9E9E);
  }

  void load(String json) {
    var list = <StatusDef>[];
    try {
      if (json.trim().isNotEmpty) {
        for (final e in (jsonDecode(json) as List)) {
          final m = e as Map;
          list.add(StatusDef((m['n'] as String).trim(), (m['c'] as num).toInt()));
        }
      }
    } catch (_) {
      list = [];
    }
    _all = normalize(list.isEmpty ? defaults : list);
  }

  static String encode(List<StatusDef> l) =>
      jsonEncode([for (final s in l) {'n': s.name, 'c': s.color}]);

  /// Keeps the built-in statuses present and in their required positions.
  static List<StatusDef> normalize(List<StatusDef> input) {
    StatusDef pick(String n) => input.firstWhere((s) => s.name == n,
        orElse: () => defaults.firstWhere((d) => d.name == n));
    final seen = <String>{_kHead.toLowerCase(), for (final t in _kTail) t.toLowerCase()};
    final mid = <StatusDef>[];
    for (final s in input) {
      if (s.name.isEmpty || seen.contains(s.name.toLowerCase())) continue;
      seen.add(s.name.toLowerCase());
      mid.add(s);
    }
    if (!mid.any((s) => s.name == 'Repairing')) {
      mid.insert(0, defaults.firstWhere((d) => d.name == 'Repairing'));
    }
    return [pick(_kHead), ...mid, for (final t in _kTail) pick(t)];
  }
}

/// All status names in order (kept as a getter so existing code still works).
List<String> get kStatuses => StatusConfig.instance.names;

const List<String> kPayMethods = ['Cash', 'UPI', 'Card'];

class Customer {
  final int? id;
  final String code;
  final String name;
  final String phone;
  final String email;
  final String address;
  final bool emailConsent;
  final DateTime createdAt;

  Customer({
    this.id,
    required this.code,
    required this.name,
    required this.phone,
    this.email = '',
    this.address = '',
    this.emailConsent = false,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  factory Customer.fromMap(Map<String, Object?> m) => Customer(
        id: m['id'] as int?,
        code: (m['code'] ?? '') as String,
        name: (m['name'] ?? '') as String,
        phone: (m['phone'] ?? '') as String,
        email: (m['email'] ?? '') as String,
        address: (m['address'] ?? '') as String,
        emailConsent: ((m['email_consent'] ?? 0) as int) == 1,
        createdAt: DateTime.tryParse((m['created_at'] ?? '') as String) ??
            DateTime.now(),
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'code': code,
        'name': name,
        'phone': phone,
        'email': email,
        'address': address,
        'email_consent': emailConsent ? 1 : 0,
        'created_at': createdAt.toIso8601String(),
      };
}

class Job {
  final int? id;
  final String jobNo;
  final String receiptNo;
  final int customerId;
  final String deviceType;
  final String brand;
  final String model;
  final String imei;
  final String accessories;
  final String problem;
  final DateTime receivedAt;
  final DateTime? expectedAt;
  final DateTime? completedAt;
  final DateTime? deliveredAt;
  final String status;
  final double repairCharge;
  final double partsCharge;
  final double discount;
  final double taxRate;
  final String notes;

  Job({
    this.id,
    required this.jobNo,
    required this.receiptNo,
    required this.customerId,
    required this.deviceType,
    required this.brand,
    required this.model,
    this.imei = '',
    this.accessories = '',
    required this.problem,
    required this.receivedAt,
    this.expectedAt,
    this.completedAt,
    this.deliveredAt,
    this.status = 'Received',
    this.repairCharge = 0,
    this.partsCharge = 0,
    this.discount = 0,
    this.taxRate = 0,
    this.notes = '',
  });

  double get subtotal => round2(repairCharge + partsCharge);
  double get taxAmount => round2((subtotal - discount) * taxRate / 100);
  double get total => round2(subtotal - discount + taxAmount);

  String get deviceTitle {
    final s = [brand, model].where((e) => e.trim().isNotEmpty).join(' ');
    return s.isEmpty ? deviceType : s;
  }

  Job copyWith({
    String? status,
    double? repairCharge,
    double? partsCharge,
    double? discount,
    double? taxRate,
    DateTime? completedAt,
    DateTime? deliveredAt,
    String? notes,
  }) =>
      Job(
        id: id,
        jobNo: jobNo,
        receiptNo: receiptNo,
        customerId: customerId,
        deviceType: deviceType,
        brand: brand,
        model: model,
        imei: imei,
        accessories: accessories,
        problem: problem,
        receivedAt: receivedAt,
        expectedAt: expectedAt,
        completedAt: completedAt ?? this.completedAt,
        deliveredAt: deliveredAt ?? this.deliveredAt,
        status: status ?? this.status,
        repairCharge: repairCharge ?? this.repairCharge,
        partsCharge: partsCharge ?? this.partsCharge,
        discount: discount ?? this.discount,
        taxRate: taxRate ?? this.taxRate,
        notes: notes ?? this.notes,
      );

  factory Job.fromMap(Map<String, Object?> m) => Job(
        id: m['id'] as int?,
        jobNo: m['job_no'] as String,
        receiptNo: (m['receipt_no'] ?? '') as String,
        customerId: m['customer_id'] as int,
        deviceType: (m['device_type'] ?? '') as String,
        brand: (m['brand'] ?? '') as String,
        model: (m['model'] ?? '') as String,
        imei: (m['imei'] ?? '') as String,
        accessories: (m['accessories'] ?? '') as String,
        problem: (m['problem'] ?? '') as String,
        receivedAt: DateTime.parse(m['received_at'] as String),
        expectedAt: _dt(m['expected_at']),
        completedAt: _dt(m['completed_at']),
        deliveredAt: _dt(m['delivered_at']),
        status: (m['status'] ?? 'Received') as String,
        repairCharge: ((m['repair_charge'] ?? 0) as num).toDouble(),
        partsCharge: ((m['parts_charge'] ?? 0) as num).toDouble(),
        discount: ((m['discount'] ?? 0) as num).toDouble(),
        taxRate: ((m['tax_rate'] ?? 0) as num).toDouble(),
        notes: (m['notes'] ?? '') as String,
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'job_no': jobNo,
        'receipt_no': receiptNo,
        'customer_id': customerId,
        'device_type': deviceType,
        'brand': brand,
        'model': model,
        'imei': imei,
        'accessories': accessories,
        'problem': problem,
        'received_at': receivedAt.toIso8601String(),
        'expected_at': expectedAt?.toIso8601String(),
        'completed_at': completedAt?.toIso8601String(),
        'delivered_at': deliveredAt?.toIso8601String(),
        'status': status,
        'repair_charge': repairCharge,
        'parts_charge': partsCharge,
        'discount': discount,
        'tax_rate': taxRate,
        'notes': notes,
      };

  static DateTime? _dt(Object? v) =>
      v == null ? null : DateTime.tryParse(v as String);
}

class Payment {
  final int? id;
  final int jobId;
  final String billNo;
  final double amount;
  final String method;
  final String kind; // advance | payment | final
  final DateTime paidAt;
  final String note;

  Payment({
    this.id,
    required this.jobId,
    required this.billNo,
    required this.amount,
    required this.method,
    this.kind = 'payment',
    DateTime? paidAt,
    this.note = '',
  }) : paidAt = paidAt ?? DateTime.now();

  factory Payment.fromMap(Map<String, Object?> m) => Payment(
        id: m['id'] as int?,
        jobId: m['job_id'] as int,
        billNo: m['bill_no'] as String,
        amount: ((m['amount'] ?? 0) as num).toDouble(),
        method: (m['method'] ?? 'Cash') as String,
        kind: (m['kind'] ?? 'payment') as String,
        paidAt: DateTime.parse(m['paid_at'] as String),
        note: (m['note'] ?? '') as String,
      );
}

class ReceiptRecord {
  final int id;
  final String receiptNo;
  final String type; // maintenance | cashier | invoice
  final int jobId;
  final int? paymentId;
  final DateTime createdAt;
  final int printCount;
  final String jobNo;
  final String customerName;
  final String customerPhone;

  ReceiptRecord({
    required this.id,
    required this.receiptNo,
    required this.type,
    required this.jobId,
    this.paymentId,
    required this.createdAt,
    required this.printCount,
    this.jobNo = '',
    this.customerName = '',
    this.customerPhone = '',
  });

  factory ReceiptRecord.fromMap(Map<String, Object?> m) => ReceiptRecord(
        id: m['id'] as int,
        receiptNo: m['receipt_no'] as String,
        type: m['type'] as String,
        jobId: m['job_id'] as int,
        paymentId: m['payment_id'] as int?,
        createdAt: DateTime.parse(m['created_at'] as String),
        printCount: (m['print_count'] ?? 0) as int,
        jobNo: (m['job_no'] ?? '') as String,
        customerName: (m['customer_name'] ?? '') as String,
        customerPhone: (m['customer_phone'] ?? '') as String,
      );
}

/// A job together with its customer and payments - everything the receipts need.
class JobDetail {
  final Job job;
  final Customer customer;
  final List<Payment> payments;

  JobDetail(this.job, this.customer, this.payments);

  double get paid => round2(payments.fold<double>(0, (s, p) => s + p.amount));
  double get balance => round2(job.total - paid);
}
