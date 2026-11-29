import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';
import 'recovery.dart';

/// A job row for lists (job + customer name + amount paid).
class JobRow {
  final Job job;
  final String customerName;
  final String customerPhone;
  final double paid;
  JobRow(this.job, this.customerName, this.customerPhone, this.paid);
  double get balance => round2(job.total - paid);
}

class DashboardStats {
  final Map<String, int> byStatus;
  final int total;
  final int completed;
  final int pending;
  final double revenueMonth;
  final List<JobRow> recent;
  DashboardStats(this.byStatus, this.total, this.completed, this.pending,
      this.revenueMonth, this.recent);
}

const Map<String, String> kDefaultSettings = {
  'statuses_json': '', // custom repair statuses (empty = built-in defaults)
  'shop_name': 'TECHNIA',
  'shop_name_ar': 'تقنية',
  'shop_address': '',
  'shop_phone': '',
  'shop_email': '',
  'shop_logo_path': '',
  'currency': '₹',
  'default_tax_rate': '0',
  'upi_id': '',
  'receipt_prefix': 'RCP-',
  'receipt_lang': 'bilingual', // english | arabic | bilingual
  'maint_paper': 'A5', // A5 | A4 | custom
  'maint_custom_w': '210', // mm, used when maint_paper = custom
  'maint_custom_h': '148', // mm
  'maint_style': 'form', // form (paper-book look) | detailed
  'form_extra': '0', // show Problem / Accessories / Advance on the form
  'form_note_ar': 'ملاحظة : المحل غير مسئول عن الجهاز بعد ٤٥ ايام من تاريخ الاستلام',
  'form_note_en': '',
  'cashier_paper': '80mm', // 80mm | 58mm | roll_custom
  'paper_presets': '[]', // saved custom sizes: [{kind: maint|roll, name, w, h}]
  'cashier_custom_w': '72', // mm roll width, used when cashier_paper = roll_custom
  'cashier_style': 'slip', // slip (same look as the paper slip) | detailed
  'slip_currency_label': 'ريال',
  'slip_code': 'TECHNIA',
  'slip_details': '0', // add job / customer / balance lines to the slip
  'printer_name': '',
  'cashier_printer_name': '',
  'pdf_save_folder': '', // Save PDF writes here without asking
  'pdf_autosave': '1', // ON: PDFs save automatically (no Save-As window); OFF: nothing is saved by the app
  'sticker_printer_name': '', // label / receipt printer used for device stickers
  'sticker_w': '50', // mm
  'sticker_h': '25', // mm
  'sticker_auto': '0', // print a sticker automatically after Save & Print
  'sticker_preview': '1', // show the preview window before a sticker prints
  'sticker_show_rn': '1',
  'sticker_show_date': '1',
  'sticker_show_name': '1',
  'sticker_show_device': '1', // brand (or device type)
  'sticker_show_problem': '1',
  'sticker_show_phone': '0',
  'sticker_show_barcode': '1', // Code 128 barcode of the receipt number
  'sticker_upper': '1', // CAPITAL LETTERS
  'sticker_label': 'SR/', // text before the receipt number
  'sticker_date_fmt': 'dd.MM.yyyy',
  'sticker_font_rn': '12',
  'sticker_font_name': '20',
  'sticker_font_info': '11',
  'sticker_problem_len': '24', // max characters of the problem text
  'terms_en':
  '1. The shop is not responsible for the device after 45 days from the received date.\n'
      '2. Repair time may vary depending on parts availability.\n'
      '3. Customer will be notified for any additional cost.',
  'terms_ar':
  '1. المحل غير مسؤول عن الجهاز بعد ٤٥ يوماً من تاريخ الاستلام.\n'
      '2. قد يختلف وقت الإصلاح حسب توفر القطع.\n'
      '3. سيتم إبلاغ العميل بأي تكلفة إضافية.',
  'thanks_msg': 'Thank you for choosing us!',
  'show_imei': '1',
  'show_accessories': '1',
  'show_signatures': '1',
  'show_terms': '1',
  'show_qr': '1',
  'show_upi_qr': '1', // per-customer UPI payment QR (amount = balance)
  'wa_enabled': '0',
  'wa_auto_ready': '1', // WhatsApp when the device becomes Ready
  'wa_auto_delivered': '1', // WhatsApp when the device is Delivered
  'wa_api': '0', // 1 = send in the background (Cloud API), 0 = open WhatsApp
  'wa_use_web': '0', // 1 = open WhatsApp Web instead of the desktop app
  'wa_country_code': '968',
  'wa_auto_enter': '1', // press Enter automatically so the message is sent
  'wa_return_to_app': '1', // after sending, bring this app back to the front
  'wa_enter_delay': '8', // seconds to wait for WhatsApp Web to load
  'wa_app_path': '', // optional: WhatsApp.exe / browser to open the chat with
  'wa_token': '',
  'wa_phone_id': '',
  'wa_tpl_ready': '',
  'wa_tpl_delivered': '',
  'wa_tpl_lang': 'en',
  'wa_msg_ready':
  'Hello {name}, your {device} (Job {job}) is ready for pickup.\nThank you, {shop} {phone}',
  'wa_msg_delivered':
  'Hello {name}, your {device} (Job {job}) has been delivered.\nThank you for choosing {shop}!',
  'email_enabled': '0',
  'brevo_api_key': '',
  'email_sender': '',
  'email_sender_name': '',
  'email_attach_pdf': '1',
  'email_subject_received': 'Your {device} has been received - {job}',
  'email_body_received':
  'Hello {name},\n\nWe have received your {device}.\nJob ID: {job}\nReceipt No: {receipt}\nExpected delivery: {expected}\n\nThank you,\n{shop}\n{phone}',
  'email_subject_ready': 'Your {device} is ready for pickup - {job}',
  'email_body_ready':
  'Hello {name},\n\nYour {device} (Job {job}) is ready for pickup.\nBalance due: {balance}\n\nThank you,\n{shop}\n{phone}',
  'email_auto_final': '1', // email automatically when delivered / returned
  'email_subject_delivered': 'Thank you - {device} delivered ({job})',
  'email_body_delivered':
  'Hello {name},\n\nYour {device} (Job {job}) has been delivered.\nTotal: {total}\nBalance: {balance}\n\nIf anything is not right, please contact us.\n\nThank you,\n{shop}\n{phone}',
  'email_subject_returned': 'Your {device} is being returned - {job}',
  'email_body_returned':
  'Hello {name},\n\nWe are sorry, we could not repair your {device} (Job {job}).\nReason: {reason}\nInspection fee: {fee}\nRefund: {refund}\n\nPlease collect your device whenever convenient.\n\nThank you,\n{shop}\n{phone}',
};

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();

  late Database _db;
  String _path = '';
  final Map<String, String> _settings = {};

  String get dbPath => _path;

  // ------------------------------------------------------------------ init
  // The database normally lives in the app's local data folder. Optionally the
  // user can pick a folder on a USB / external drive (Settings > Backup &
  // Security). That choice is saved in a tiny pointer file that always stays in
  // the local folder (data_location.txt) - it can't live in the DB itself.
  final ValueNotifier<String?> driveIssue = ValueNotifier<String?>(null);
  String _defaultDir = '';
  String _customDir = '';
  bool _ffiReady = false;

  bool get usingCustomLocation => _customDir.isNotEmpty;
  String get dataFolder => _path.isEmpty ? '' : p.dirname(_path);
  File get _pointerFile => File(p.join(_defaultDir, 'data_location.txt'));

  Future<void> init() async {
    if (!_ffiReady) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      _ffiReady = true;
    }
    final dir = await getApplicationSupportDirectory();
    _defaultDir = dir.path;
    await Directory(_defaultDir).create(recursive: true);
    _customDir = '';
    try {
      if (await _pointerFile.exists()) {
        _customDir = (await _pointerFile.readAsString()).trim();
      }
    } catch (_) {}
    if (_customDir.isNotEmpty && !await _writable(_customDir)) {
      // Drive unplugged / letter changed: do NOT open or create any database,
      // the app shows a "drive not found" screen instead.
      driveIssue.value = _customDir;
      return;
    }
    _path = p.join(_customDir.isNotEmpty ? _customDir : _defaultDir, 'technia.db');
    await _open();
    driveIssue.value = null;
  }

  Future<bool> _writable(String dir) async {
    try {
      if (!await Directory(dir).exists()) return false;
      final f = File(p.join(dir, '.technia_write_test'));
      await f.writeAsString('ok', flush: true);
      await f.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> folderHasData(String dir) =>
      File(p.join(dir, 'technia.db')).exists();

  /// Settings: move to [dir]. Copies the current database there, or - if
  /// [useExisting] and the folder already has technia.db - uses that one.
  /// The old local file is left in place as a safety copy.
  /// Returns null on success, otherwise an error message.
  Future<String?> moveDataTo(String dir, {required bool useExisting}) async {
    if (!await _writable(dir)) {
      return 'Cannot write to this folder. Check the drive and try again.';
    }
    final target = p.join(dir, 'technia.db');
    if (p.equals(target, _path)) return null;
    await _db.close();
    try {
      if (!(useExisting && await File(target).exists())) {
        await File(_path).copy(target);
        if (await File(target).length() != await File(_path).length()) {
          throw 'copy incomplete';
        }
      }
      await _pointerFile.writeAsString(dir, flush: true);
      _customDir = dir;
      _path = target;
      await _open();
      return null;
    } catch (e) {
      await _open(); // reopen the old database, nothing was changed
      return 'Could not move the data: $e';
    }
  }

  /// Settings: go back to the default local folder (current data is copied).
  Future<String?> useDefaultLocation() async {
    final target = p.join(_defaultDir, 'technia.db');
    await _db.close();
    try {
      await File(_path).copy(target);
      if (await _pointerFile.exists()) await _pointerFile.delete();
      _customDir = '';
      _path = target;
      await _open();
      return null;
    } catch (e) {
      await _open();
      return 'Could not switch back: $e';
    }
  }

  /// "Drive not found" screen: use another folder (opens technia.db if it is
  /// there, otherwise starts an empty database in it).
  Future<String?> pointToFolder(String dir) async {
    if (!await _writable(dir)) return 'Cannot write to this folder.';
    try {
      await _pointerFile.writeAsString(dir, flush: true);
      _customDir = dir;
      _path = p.join(dir, 'technia.db');
      await _open();
      driveIssue.value = null;
      return null;
    } catch (e) {
      return 'Could not open the folder: $e';
    }
  }

  /// "Drive not found" screen: give up on the drive and use local data.
  Future<void> useLocalAfterMissing() async {
    try {
      if (await _pointerFile.exists()) await _pointerFile.delete();
    } catch (_) {}
    _customDir = '';
    _path = p.join(_defaultDir, 'technia.db');
    await _open();
    driveIssue.value = null;
  }

  Future<void> _open() async {
    _db = await databaseFactory.openDatabase(
      _path,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: _create,
      ),
    );
    await _ensureSchema();
    await _loadSettings();
  }

  /// The database is created with version 1 and has no upgrade step, so a
  /// database made by an older build could be missing newer columns (which
  /// breaks saving / emailing with cryptic errors). Add any missing column.
  Future<void> _ensureSchema() async {
    const needed = <String, Map<String, String>>{
      'customers': {
        'email': "TEXT DEFAULT ''",
        'address': "TEXT DEFAULT ''",
        'email_consent': 'INTEGER DEFAULT 0',
      },
      'jobs': {
        'imei': 'TEXT',
        'accessories': 'TEXT',
        'expected_at': 'TEXT',
        'completed_at': 'TEXT',
        'delivered_at': 'TEXT',
        'repair_charge': 'REAL DEFAULT 0',
        'parts_charge': 'REAL DEFAULT 0',
        'discount': 'REAL DEFAULT 0',
        'tax_rate': 'REAL DEFAULT 0',
        'notes': "TEXT DEFAULT ''",
      },
      'payments': {'note': "TEXT DEFAULT ''"},
      'receipts': {'payment_id': 'INTEGER', 'print_count': 'INTEGER DEFAULT 0'},
    };
    try {
      for (final t in needed.entries) {
        final info = await _db.rawQuery('PRAGMA table_info(${t.key})');
        final have = {for (final r in info) r['name'] as String};
        for (final c in t.value.entries) {
          if (!have.contains(c.key)) {
            await _db.execute('ALTER TABLE ${t.key} ADD COLUMN ${c.key} ${c.value}');
          }
        }
      }
    } catch (_) {
      // never block the app from starting because of the guard itself
    }
  }

  Future<void> _create(Database db, int v) async {
    await db.execute('''CREATE TABLE users(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      username TEXT UNIQUE NOT NULL,
      password_hash TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE customers(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      code TEXT NOT NULL,
      name TEXT NOT NULL,
      phone TEXT NOT NULL,
      email TEXT DEFAULT '',
      address TEXT DEFAULT '',
      email_consent INTEGER DEFAULT 0,
      created_at TEXT NOT NULL)''');
    await db.execute('CREATE INDEX idx_cust_phone ON customers(phone)');
    await db.execute('''CREATE TABLE jobs(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      job_no TEXT UNIQUE NOT NULL,
      receipt_no TEXT NOT NULL,
      customer_id INTEGER NOT NULL REFERENCES customers(id),
      device_type TEXT, brand TEXT, model TEXT, imei TEXT,
      accessories TEXT, problem TEXT,
      received_at TEXT NOT NULL,
      expected_at TEXT, completed_at TEXT, delivered_at TEXT,
      status TEXT NOT NULL DEFAULT 'Received',
      repair_charge REAL DEFAULT 0,
      parts_charge REAL DEFAULT 0,
      discount REAL DEFAULT 0,
      tax_rate REAL DEFAULT 0,
      notes TEXT DEFAULT '')''');
    await db.execute('''CREATE TABLE job_history(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      job_id INTEGER NOT NULL REFERENCES jobs(id),
      status TEXT NOT NULL,
      at TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE payments(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      job_id INTEGER NOT NULL REFERENCES jobs(id),
      bill_no TEXT NOT NULL,
      amount REAL NOT NULL,
      method TEXT NOT NULL,
      kind TEXT NOT NULL,
      paid_at TEXT NOT NULL,
      note TEXT DEFAULT '')''');
    await db.execute('''CREATE TABLE receipts(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      receipt_no TEXT NOT NULL,
      type TEXT NOT NULL,
      job_id INTEGER NOT NULL REFERENCES jobs(id),
      payment_id INTEGER,
      created_at TEXT NOT NULL,
      print_count INTEGER DEFAULT 0)''');
    await db.execute('''CREATE TABLE counters(
      k TEXT PRIMARY KEY, val INTEGER NOT NULL)''');
    await db.execute('''CREATE TABLE settings(
      k TEXT PRIMARY KEY, v TEXT)''');
    await db.insert('users',
        {'username': 'admin', 'password_hash': _hash('admin123')});
  }

  String _hash(String pw) =>
      sha256.convert(utf8.encode('fixpro::$pw')).toString();

  // -------------------------------------------------------------- settings
  Future<void> _loadSettings() async {
    _settings.clear();
    final rows = await _db.query('settings');
    for (final r in rows) {
      _settings[r['k'] as String] = (r['v'] ?? '') as String;
    }
    StatusConfig.instance.load(setting('statuses_json'));
  }

  String setting(String key) => _settings[key] ?? kDefaultSettings[key] ?? '';
  bool flag(String key) => setting(key) == '1';
  double numSetting(String key) => double.tryParse(setting(key)) ?? 0;

  Future<void> saveSettings(Map<String, String> values) async {
    final b = _db.batch();
    values.forEach((k, v) {
      b.insert('settings', {'k': k, 'v': v},
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
    await b.commit(noResult: true);
    _settings.addAll(values);
    if (values.containsKey('statuses_json')) {
      StatusConfig.instance.load(setting('statuses_json'));
    }
  }

  /// Number of jobs currently in [status].
  Future<int> countJobsWithStatus(String status) async {
    final r = await _db.rawQuery('SELECT COUNT(*) AS n FROM jobs WHERE status = ?', [status]);
    return (r.first['n'] as int?) ?? 0;
  }

  /// Renames a status everywhere (jobs + timeline history).
  Future<void> renameStatus(String from, String to) async {
    await _db.transaction((tx) async {
      await tx.update('jobs', {'status': to}, where: 'status = ?', whereArgs: [from]);
      await tx.update('job_history', {'status': to}, where: 'status = ?', whereArgs: [from]);
    });
  }

  String money(num v) {
    final f = NumberFormat('#,##0.00');
    return '${setting('currency')}${f.format(v)}';
  }

  // ------------------------------------------------------------------ auth
  Future<bool> login(String username, String password) async {
    final r = await _db.query('users',
        where: 'username = ? AND password_hash = ?',
        whereArgs: [username.trim(), _hash(password)]);
    return r.isNotEmpty;
  }

  Future<bool> changePassword(
      String username, String oldPw, String newPw) async {
    if (!await login(username, oldPw)) return false;
    await _db.update('users', {'password_hash': _hash(newPw)},
        where: 'username = ?', whereArgs: [username]);
    return true;
  }

  /// Renames [oldName] to [newName] after checking [password].
  /// Returns null on success, otherwise an error message.
  Future<String?> changeUsername(
      String oldName, String password, String newName) async {
    final n = newName.trim();
    if (n.length < 3) return 'Username must be at least 3 characters.';
    if (n.contains(RegExp(r'\s'))) return 'Username cannot contain spaces.';
    if (!await login(oldName, password)) return 'Current password is wrong.';
    if (n == oldName.trim()) return null;
    final taken = await _db.query('users',
        where: 'username = ? COLLATE NOCASE', whereArgs: [n]);
    if (taken.isNotEmpty) return 'That username is already used.';
    await _db.update('users', {'username': n},
        where: 'username = ?', whereArgs: [oldName.trim()]);
    await saveSettings({'last_user': n});
    return null;
  }

  // ------------------------------------------------- forgotten password
  int _recoveryFails = 0;
  DateTime? _recoveryLockedUntil;

  /// Resets [username]'s password when [code] is the developer recovery code.
  /// Returns null on success, otherwise an error message.
  Future<String?> resetPasswordWithRecovery(
      String username, String code, String newPw) async {
    final until = _recoveryLockedUntil;
    if (until != null && DateTime.now().isBefore(until)) {
      return 'Too many wrong attempts. Try again in a few minutes.';
    }
    if (!Recovery.verify(code)) {
      _recoveryFails++;
      if (_recoveryFails >= 5) {
        _recoveryFails = 0;
        _recoveryLockedUntil = DateTime.now().add(const Duration(minutes: 5));
      }
      return 'Wrong recovery code.';
    }
    _recoveryFails = 0;
    final n = await _db.update('users', {'password_hash': _hash(newPw)},
        where: 'username = ?', whereArgs: [username.trim()]);
    return n == 0 ? 'User not found.' : null;
  }

  // -------------------------------------------------------------- counters
  Future<int> _next(DatabaseExecutor tx, String k) async {
    final r = await tx.query('counters', where: 'k = ?', whereArgs: [k]);
    if (r.isEmpty) {
      await tx.insert('counters', {'k': k, 'val': 1});
      return 1;
    }
    final v = (r.first['val'] as int) + 1;
    await tx.update('counters', {'val': v}, where: 'k = ?', whereArgs: [k]);
    return v;
  }

  /// Lets the shop continue numbering from an existing paper receipt book.
  Future<void> setNextReceiptNumber(int next) async {
    await _db.insert('counters', {'k': 'receipt', 'val': next - 1},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> peekNextReceiptNumber() async {
    final r = await _db.query('counters', where: "k = 'receipt'");
    return r.isEmpty ? 1 : (r.first['val'] as int) + 1;
  }

  String _pad(int n, int w) => n.toString().padLeft(w, '0');

  // ------------------------------------------------------------- customers
  Future<List<Customer>> searchCustomers(String q) async {
    final like = '%${q.trim()}%';
    final r = q.trim().isEmpty
        ? await _db.query('customers', orderBy: 'id DESC', limit: 200)
        : await _db.query('customers',
        where: 'name LIKE ? OR phone LIKE ? OR code LIKE ? OR email LIKE ?',
        whereArgs: [like, like, like, like],
        orderBy: 'id DESC',
        limit: 200);
    return r.map(Customer.fromMap).toList();
  }

  Future<Customer?> customerByPhone(String phone) async {
    final r = await _db.query('customers',
        where: 'phone = ?', whereArgs: [phone.trim()], limit: 1);
    return r.isEmpty ? null : Customer.fromMap(r.first);
  }

  Future<Customer?> customerById(int id) async {
    final r = await _db.query('customers',
        where: 'id = ?', whereArgs: [id], limit: 1);
    return r.isEmpty ? null : Customer.fromMap(r.first);
  }

  Future<Customer> saveCustomer(Customer c) async {
    if (c.id == null) {
      return _db.transaction((tx) async {
        final n = await _next(tx, 'customer');
        final nc = Customer(
            code: 'C-${_pad(n, 6)}',
            name: c.name,
            phone: c.phone,
            email: c.email,
            address: c.address,
            emailConsent: c.emailConsent);
        final id = await tx.insert('customers', nc.toMap());
        return Customer.fromMap({...nc.toMap(), 'id': id});
      });
    }
    await _db.update('customers', c.toMap(),
        where: 'id = ?', whereArgs: [c.id]);
    return c;
  }

  Future<void> setEmailConsent(int customerId, bool v) async {
    await _db.update('customers', {'email_consent': v ? 1 : 0},
        where: 'id = ?', whereArgs: [customerId]);
  }

  // ------------------------------------------------------------------ jobs
  /// Registers customer (or reuses by phone) + device, generates job ID and
  /// maintenance receipt number, optionally records an advance payment.
  Future<JobDetail> createJob({
    required String customerName,
    required String phone,
    String email = '',
    String address = '',
    required String deviceType,
    required String brand,
    required String model,
    String imei = '',
    String accessories = '',
    required String problem,
    DateTime? expectedAt,
    double estimate = 0,
    double advance = 0,
    String advanceMethod = 'Cash',
    bool emailConsent = false,
  }) async {
    final id = await _db.transaction<int>((tx) async {
      final now = DateTime.now();
      // customer
      int custId;
      final ex = await tx.query('customers',
          where: 'phone = ?', whereArgs: [phone.trim()], limit: 1);
      if (ex.isNotEmpty) {
        custId = ex.first['id'] as int;
        await tx.update(
            'customers',
            {
              'name': customerName.trim(),
              if (email.trim().isNotEmpty) 'email': email.trim().toLowerCase(),
              if (address.trim().isNotEmpty) 'address': address.trim(),
              if (emailConsent) 'email_consent': 1,
            },
            where: 'id = ?',
            whereArgs: [custId]);
      } else {
        final n = await _next(tx, 'customer');
        custId = await tx.insert(
            'customers',
            Customer(
                code: 'C-${_pad(n, 6)}',
                name: customerName.trim(),
                phone: phone.trim(),
                email: email.trim().toLowerCase(),
                address: address.trim(),
                emailConsent: emailConsent)
                .toMap());
      }
      // numbers
      final jn = await _next(tx, 'job_${now.year}');
      final jobNo = 'SR-${now.year}-${_pad(jn, 4)}';
      final rn = await _next(tx, 'receipt');
      final receiptNo = '${setting('receipt_prefix')}${_pad(rn, 4)}';

      final job = Job(
        jobNo: jobNo,
        receiptNo: receiptNo,
        customerId: custId,
        deviceType: deviceType.trim(),
        brand: brand.trim(),
        model: model.trim(),
        imei: imei.trim(),
        accessories: accessories.trim(),
        problem: problem.trim(),
        receivedAt: now,
        expectedAt: expectedAt,
        repairCharge: estimate,
        taxRate: numSetting('default_tax_rate'),
      );
      final jobId = await tx.insert('jobs', job.toMap());
      await tx.insert('job_history',
          {'job_id': jobId, 'status': 'Received', 'at': now.toIso8601String()});
      await tx.insert('receipts', {
        'receipt_no': receiptNo,
        'type': 'maintenance',
        'job_id': jobId,
        'created_at': now.toIso8601String(),
        'print_count': 0,
      });
      if (advance > 0) {
        await _insertPayment(tx, jobId, advance, advanceMethod, 'advance', '');
      }
      return jobId;
    });
    return (await jobDetail(id))!;
  }

  Future<Job?> jobById(int id) async {
    final r = await _db.query('jobs', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : Job.fromMap(r.first);
  }

  Future<Job?> jobByNo(String jobNo) async {
    final r = await _db.query('jobs',
        where: 'job_no = ? COLLATE NOCASE', whereArgs: [jobNo.trim()]);
    return r.isEmpty ? null : Job.fromMap(r.first);
  }

  Future<JobDetail?> jobDetail(int jobId) async {
    final job = await jobById(jobId);
    if (job == null) return null;
    final c = await customerById(job.customerId);
    if (c == null) return null;
    return JobDetail(job, c, await paymentsOf(jobId));
  }

  Future<List<Payment>> paymentsOf(int jobId) async {
    final r = await _db.query('payments',
        where: 'job_id = ?', whereArgs: [jobId], orderBy: 'id ASC');
    return r.map(Payment.fromMap).toList();
  }

  Future<List<JobRow>> listJobs(
      {String? status, String query = '', int limit = 500, int? customerId}) async {
    final where = <String>[];
    final args = <Object?>[];
    if (status != null) {
      where.add('j.status = ?');
      args.add(status);
    }
    if (customerId != null) {
      where.add('j.customer_id = ?');
      args.add(customerId);
    }
    if (query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add(
          '(j.job_no LIKE ? OR c.name LIKE ? OR c.phone LIKE ? OR j.brand LIKE ? OR j.model LIKE ? OR j.imei LIKE ? OR j.receipt_no LIKE ?)');
      args.addAll([like, like, like, like, like, like, like]);
    }
    final sql = '''
      SELECT j.*, c.name AS customer_name, c.phone AS customer_phone,
        (SELECT COALESCE(SUM(amount),0) FROM payments p WHERE p.job_id = j.id) AS paid
      FROM jobs j JOIN customers c ON c.id = j.customer_id
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
      ORDER BY j.id DESC LIMIT $limit''';
    final r = await _db.rawQuery(sql, args);
    return r
        .map((m) => JobRow(Job.fromMap(m), (m['customer_name'] ?? '') as String,
        (m['customer_phone'] ?? '') as String, ((m['paid'] ?? 0) as num).toDouble()))
        .toList();
  }

  Future<void> updateStatus(int jobId, String status) async {
    final now = DateTime.now();
    await _db.transaction((tx) async {
      final vals = <String, Object?>{'status': status};
      if (status == 'Ready') vals['completed_at'] = now.toIso8601String();
      if (status == 'Returned') vals['delivered_at'] = now.toIso8601String();
      if (status == 'Delivered') {
        vals['delivered_at'] = now.toIso8601String();
        final cur = await tx.query('jobs',
            columns: ['completed_at'], where: 'id = ?', whereArgs: [jobId]);
        if (cur.isNotEmpty && cur.first['completed_at'] == null) {
          vals['completed_at'] = now.toIso8601String();
        }
      }
      await tx.update('jobs', vals, where: 'id = ?', whereArgs: [jobId]);
      await tx.insert('job_history',
          {'job_id': jobId, 'status': status, 'at': now.toIso8601String()});
    });
  }

  /// Closes a job whose device could not be repaired and hands it back.
  /// Charges are replaced by an optional [inspectionFee] (parts waived). If the
  /// customer already paid more than the fee, the difference is recorded as a
  /// refund (negative payment). Returns the refund amount (0 if none).
  Future<double> returnUnrepaired(int jobId,
      {required String reason,
        double inspectionFee = 0,
        String refundMethod = 'Cash'}) async {
    final now = DateTime.now();
    double refund = 0;
    await _db.transaction((tx) async {
      final jr = await tx.query('jobs', where: 'id = ?', whereArgs: [jobId]);
      if (jr.isEmpty) return;
      final oldNotes = (jr.first['notes'] ?? '') as String;
      final line =
          'Returned unrepaired (${DateFormat('yyyy-MM-dd').format(now)})${reason.isEmpty ? '' : ': $reason'}';
      await tx.update(
          'jobs',
          {
            'status': 'Returned',
            'delivered_at': now.toIso8601String(),
            'repair_charge': round2(inspectionFee),
            'parts_charge': 0,
            'discount': 0,
            'tax_rate': 0,
            'notes': oldNotes.isEmpty ? line : '$oldNotes\n$line',
          },
          where: 'id = ?',
          whereArgs: [jobId]);
      await tx.insert('job_history',
          {'job_id': jobId, 'status': 'Returned', 'at': now.toIso8601String()});
      final pr = await tx.rawQuery(
          'SELECT COALESCE(SUM(amount),0) AS s FROM payments WHERE job_id = ?',
          [jobId]);
      final paid = ((pr.first['s'] ?? 0) as num).toDouble();
      final over = round2(paid - inspectionFee);
      if (over > 0.009) {
        refund = over;
        await _insertPayment(
            tx, jobId, -over, refundMethod, 'refund', 'Refund - device returned unrepaired');
      }
    });
    return refund;
  }

  Future<List<Map<String, Object?>>> historyOf(int jobId) =>
      _db.query('job_history',
          where: 'job_id = ?', whereArgs: [jobId], orderBy: 'id ASC');

  Future<void> updateCharges(int jobId,
      {required double repair,
        required double parts,
        required double discount,
        required double taxRate}) async {
    await _db.update(
        'jobs',
        {
          'repair_charge': repair,
          'parts_charge': parts,
          'discount': discount,
          'tax_rate': taxRate,
        },
        where: 'id = ?',
        whereArgs: [jobId]);
  }

  Future<void> updateNotes(int jobId, String notes) => _db.update(
      'jobs', {'notes': notes},
      where: 'id = ?', whereArgs: [jobId]);

  // -------------------------------------------------------------- payments
  Future<Payment> _insertPayment(DatabaseExecutor tx, int jobId, double amount,
      String method, String kind, String note) async {
    final now = DateTime.now();
    final n = await _next(tx, 'bill');
    final billNo = 'BILL-${_pad(n, 6)}';
    final id = await tx.insert('payments', {
      'job_id': jobId,
      'bill_no': billNo,
      'amount': round2(amount),
      'method': method,
      'kind': kind,
      'paid_at': now.toIso8601String(),
      'note': note,
    });
    await tx.insert('receipts', {
      'receipt_no': billNo,
      'type': 'cashier',
      'job_id': jobId,
      'payment_id': id,
      'created_at': now.toIso8601String(),
      'print_count': 0,
    });
    return Payment(
        id: id,
        jobId: jobId,
        billNo: billNo,
        amount: round2(amount),
        method: method,
        kind: kind,
        paidAt: now,
        note: note);
  }

  /// Saves the job's price (charges) AND records the payment in one database
  /// transaction: either both are stored or neither, so the dashboard, status
  /// list, receipts and customer history can never disagree.
  Future<Payment> saveChargesAndPay(int jobId,
      {required double repair,
        required double parts,
        required double discount,
        required double taxRate,
        required double amount,
        required String method,
        required String kind,
        String note = ''}) {
    return _db.transaction((tx) async {
      await tx.update(
          'jobs',
          {
            'repair_charge': repair,
            'parts_charge': parts,
            'discount': discount,
            'tax_rate': taxRate,
          },
          where: 'id = ?',
          whereArgs: [jobId]);
      return _insertPayment(tx, jobId, amount, method, kind, note);
    });
  }

  /// Records a payment and generates its cashier receipt record.
  Future<Payment> addPayment(int jobId, double amount, String method,
      {String kind = 'payment', String note = ''}) {
    return _db.transaction(
            (tx) => _insertPayment(tx, jobId, amount, method, kind, note));
  }

  // -------------------------------------------------------------- receipts
  Future<List<ReceiptRecord>> listReceipts(
      {String? type, String query = '', int limit = 500}) async {
    final where = <String>[];
    final args = <Object?>[];
    if (type != null) {
      where.add('r.type = ?');
      args.add(type);
    }
    if (query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add(
          '(r.receipt_no LIKE ? OR j.job_no LIKE ? OR c.name LIKE ? OR c.phone LIKE ?)');
      args.addAll([like, like, like, like]);
    }
    final r = await _db.rawQuery('''
      SELECT r.*, j.job_no AS job_no, c.name AS customer_name, c.phone AS customer_phone
      FROM receipts r
      JOIN jobs j ON j.id = r.job_id
      JOIN customers c ON c.id = j.customer_id
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
      ORDER BY r.id DESC LIMIT $limit''', args);
    return r.map(ReceiptRecord.fromMap).toList();
  }

  Future<ReceiptRecord?> maintenanceReceiptOf(int jobId) async {
    final r = await listReceiptsForJob(jobId, 'maintenance');
    return r.isEmpty ? null : r.first;
  }

  Future<List<ReceiptRecord>> listReceiptsForJob(int jobId, String type) async {
    final r = await _db.rawQuery('''
      SELECT r.*, j.job_no AS job_no, c.name AS customer_name, c.phone AS customer_phone
      FROM receipts r JOIN jobs j ON j.id = r.job_id
      JOIN customers c ON c.id = j.customer_id
      WHERE r.job_id = ? AND r.type = ? ORDER BY r.id DESC''', [jobId, type]);
    return r.map(ReceiptRecord.fromMap).toList();
  }

  /// One final invoice per job (re-used if it already exists).
  Future<ReceiptRecord> ensureInvoice(int jobId) async {
    final ex = await listReceiptsForJob(jobId, 'invoice');
    if (ex.isNotEmpty) return ex.first;
    final now = DateTime.now();
    await _db.transaction((tx) async {
      // re-check inside the transaction so two quick calls can't create two invoices
      final again = await tx.query('receipts',
          where: "job_id = ? AND type = 'invoice'", whereArgs: [jobId], limit: 1);
      if (again.isNotEmpty) return;
      final n = await _next(tx, 'invoice_${now.year}');
      await tx.insert('receipts', {
        'receipt_no': 'INV-${now.year}-${_pad(n, 4)}',
        'type': 'invoice',
        'job_id': jobId,
        'created_at': now.toIso8601String(),
        'print_count': 0,
      });
    });
    return (await listReceiptsForJob(jobId, 'invoice')).first;
  }

  Future<void> markPrinted(int receiptId) async {
    await _db.rawUpdate(
        'UPDATE receipts SET print_count = print_count + 1 WHERE id = ?',
        [receiptId]);
  }

  // ------------------------------------------------------------- dashboard
  Future<DashboardStats> dashboard() async {
    final byStatus = {for (final s in kStatuses) s: 0};
    final rows = await _db
        .rawQuery('SELECT status, COUNT(*) AS n FROM jobs GROUP BY status');
    for (final r in rows) {
      byStatus[r['status'] as String] = r['n'] as int;
    }
    final total = byStatus.values.fold<int>(0, (a, b) => a + b);
    final completed = (byStatus['Ready'] ?? 0) + (byStatus['Delivered'] ?? 0);
    // Returned jobs are closed: they are neither completed repairs nor pending.
    final pending = total - completed - (byStatus['Returned'] ?? 0);
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1).toIso8601String();
    final rev = await _db.rawQuery(
        'SELECT COALESCE(SUM(amount),0) AS s FROM payments WHERE paid_at >= ?',
        [monthStart]);
    final revenue = ((rev.first['s'] ?? 0) as num).toDouble();
    final recent = await listJobs(limit: 8);
    return DashboardStats(byStatus, total, completed, pending, revenue, recent);
  }

  /// Token number of a payment within its day (001, 002, ...).
  Future<int> dailySeq(Payment p) async {
    final day =
    DateTime(p.paidAt.year, p.paidAt.month, p.paidAt.day).toIso8601String();
    final r = await _db.rawQuery(
        'SELECT COUNT(*) AS n FROM payments WHERE paid_at >= ? AND id <= ?',
        [day, p.id ?? 0]);
    return (r.first['n'] as int?) ?? 1;
  }

  // ---------------------------------------------------------------- delete
  Future<void> _deleteJobTx(DatabaseExecutor tx, int jobId) async {
    await tx.delete('receipts', where: 'job_id = ?', whereArgs: [jobId]);
    await tx.delete('payments', where: 'job_id = ?', whereArgs: [jobId]);
    await tx.delete('job_history', where: 'job_id = ?', whereArgs: [jobId]);
    await tx.delete('jobs', where: 'id = ?', whereArgs: [jobId]);
  }

  /// Deletes a job with its payments, receipts and history.
  Future<void> deleteJob(int jobId) =>
      _db.transaction((tx) => _deleteJobTx(tx, jobId));

  /// Deletes a customer and ALL of their jobs, payments and receipts.
  Future<void> deleteCustomer(int customerId) async {
    await _db.transaction((tx) async {
      final jobs = await tx.query('jobs',
          columns: ['id'], where: 'customer_id = ?', whereArgs: [customerId]);
      for (final j in jobs) {
        await _deleteJobTx(tx, j['id'] as int);
      }
      await tx.delete('customers', where: 'id = ?', whereArgs: [customerId]);
    });
  }

  /// Deletes one payment and its cashier receipt (balance updates automatically).
  Future<void> deletePayment(int paymentId) async {
    await _db.transaction((tx) async {
      await tx.delete('receipts',
          where: 'payment_id = ?', whereArgs: [paymentId]);
      await tx.delete('payments', where: 'id = ?', whereArgs: [paymentId]);
    });
  }

  // ----------------------------------------------------------------- reset
  /// Backup file written automatically just before the last reset.
  String? lastResetBackup;

  /// Deletes ALL customers, jobs, payments, receipts, history and numbering
  /// counters (numbers start again from 1). The login account stays. With
  /// [alsoSettings] the shop details / printer / template settings go back to
  /// their defaults too. Needs the logged-in user's password.
  /// A backup is saved first (in "Backups" next to the database).
  /// Returns null on success, otherwise an error message.
  Future<String?> resetDatabase(String username, String password,
      {bool alsoSettings = false}) async {
    if (!await login(username, password)) return 'Wrong password.';
    try {
      final dir = Directory(p.join(dataFolder, 'Backups'));
      await dir.create(recursive: true);
      lastResetBackup = await backupTo(dir.path);
    } catch (e) {
      return 'Could not make the safety backup, nothing was deleted: $e';
    }
    await _db.transaction((tx) async {
      for (final t in [
        'receipts',
        'payments',
        'job_history',
        'jobs',
        'customers',
        'counters',
      ]) {
        await tx.delete(t);
      }
      if (alsoSettings) await tx.delete('settings');
      try {
        await tx.execute(
            "DELETE FROM sqlite_sequence WHERE name IN ('receipts','payments','job_history','jobs','customers')");
      } catch (_) {}
    });
    if (alsoSettings) await _loadSettings();
    return null;
  }

  // ---------------------------------------------------------------- backup
  Future<String> backupTo(String dir) async {
    final name =
        'technia_backup_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.db';
    final dest = p.join(dir, name);
    await File(_path).copy(dest);
    return dest;
  }

  Future<void> restoreFrom(String file) async {
    await _db.close();
    await File(file).copy(_path);
    await _open();
  }
}