import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../db/app_db.dart';
import '../models/models.dart';
import '../widgets/common.dart' show isValidGmail, cleanEmail;
import 'pdf_service.dart';

class EmailResult {
  final bool ok;
  final String message;
  EmailResult(this.ok, this.message);
}

/// Sends transactional email through Brevo (https://www.brevo.com).
/// Needs internet, a Brevo API key and a verified sender address.
/// Only customers who gave consent AND have an email address are emailed.
class EmailService {
  static final _db = AppDb.instance;
  static const _endpoint = 'https://api.brevo.com/v3/smtp/email';

  static bool get configured =>
      _db.flag('email_enabled') &&
      _db.setting('brevo_api_key').trim().isNotEmpty &&
      _db.setting('email_sender').trim().isNotEmpty;

  static bool canEmail(Customer c) =>
      c.emailConsent && isValidGmail(c.email);

  /// Why an email cannot be sent right now, or null when everything is OK.
  static String? unavailableReason(Customer c) {
    if (!_db.flag('email_enabled')) {
      return 'Email is turned off. Enable it in Settings > Email (Brevo).';
    }
    if (_db.setting('brevo_api_key').trim().isEmpty ||
        _db.setting('email_sender').trim().isEmpty) {
      return 'Email is not set up. Add the Brevo API key and sender email in Settings > Email (Brevo).';
    }
    if (!isValidGmail(c.email)) {
      return '${c.name} has no valid Gmail address (must be name@gmail.com).';
    }
    if (!c.emailConsent) {
      return '${c.name} has not given consent for emails.';
    }
    return null;
  }

  static String render(String tpl, JobDetail d, [Map<String, String> extra = const {}]) {
    final f = DateFormat('dd-MM-yyyy');
    var out = tpl;
    extra.forEach((k, v) => out = out.replaceAll('{$k}', v));
    return out
        .replaceAll('{name}', d.customer.name)
        .replaceAll('{device}', d.job.deviceTitle)
        .replaceAll('{job}', d.job.jobNo)
        .replaceAll('{receipt}', d.job.receiptNo)
        .replaceAll('{shop}', _db.setting('shop_name'))
        .replaceAll('{phone}', _db.setting('shop_phone'))
        .replaceAll('{balance}', _db.money(d.balance < 0 ? 0 : d.balance))
        .replaceAll('{total}', _db.money(d.job.total))
        .replaceAll('{bill}', '')
        .replaceAll('{expected}',
            d.job.expectedAt == null ? '-' : f.format(d.job.expectedAt!));
  }

  /// kind: 'received' (attaches the maintenance receipt PDF) or 'ready'.
  ///
  /// For 'ready', [attachBill] decides how the bill is handled:
  ///  - true  -> the bill is attached: the cashier bill of [billPayment] if
  ///             given, otherwise the final invoice PDF
  ///  - false -> nothing is attached; the email only mentions the bill
  ///             (total / paid / balance due)
  ///  - null  -> no bill section at all (old behaviour)
  static Future<EmailResult> notify(JobDetail d, String kind,
      {Map<String, String> extra = const {}, bool? attachBill, Payment? billPayment}) async {
    try {
      return await _notify(d, kind,
          extra: extra, attachBill: attachBill, billPayment: billPayment);
    } catch (e) {
      // e.g. the PDF could not be generated - show it instead of failing silently
      return EmailResult(false, 'Email was not sent - could not prepare it: $e');
    }
  }

  static Future<EmailResult> _notify(JobDetail d, String kind,
      {Map<String, String> extra = const {}, bool? attachBill, Payment? billPayment}) async {
    final subject = render(_db.setting('email_subject_$kind'), d, extra);
    List<int>? pdf;
    String? pdfName;
    var tpl = _db.setting('email_body_$kind');
    var ex = extra;
    if (kind == 'received' && _db.flag('email_attach_pdf')) {
      pdf = await ReceiptPdf.maintenance(d);
      pdfName = '${d.job.receiptNo}.pdf';
    }
    if (kind == 'ready' && attachBill != null) {
      // The default template already prints "Balance due", so only repeat it
      // in the bill block when the template does not use {balance}.
      final balLine = tpl.contains('{balance}')
          ? ''
          : '\nBalance due: ${_db.money(d.balance < 0 ? 0 : d.balance)}';
      final amounts = 'Total: ${_db.money(d.job.total)}\nPaid: ${_db.money(d.paid)}$balLine';
      String bill;
      if (attachBill) {
        if (billPayment != null) {
          pdf = await ReceiptPdf.cashier(d, billPayment);
          pdfName = '${billPayment.billNo}.pdf';
          bill = 'Your bill (${billPayment.billNo}) is attached to this email.\n$amounts';
        } else {
          final inv = await _db.ensureInvoice(d.job.id!);
          pdf = await ReceiptPdf.invoice(d, inv.receiptNo);
          pdfName = '${inv.receiptNo}.pdf';
          bill = 'Your bill (${inv.receiptNo}) is attached to this email.\n$amounts';
        }
      } else {
        bill = 'Bill details (your bill will be given to you when you collect the device):\n$amounts';
      }
      ex = {...extra, 'bill': bill};
      if (!tpl.contains('{bill}')) {
        // Put the bill section just before the closing paragraph (thanks / signature).
        final i = tpl.lastIndexOf('\n\n');
        tpl = i < 0 ? '$tpl\n\n{bill}' : '${tpl.substring(0, i)}\n\n{bill}${tpl.substring(i)}';
      }
    }
    final text = render(tpl, d, ex);
    return send(
        customer: d.customer,
        subject: subject,
        text: text,
        attachment: pdf,
        attachmentName: pdfName);
  }

  /// Automatic email when a job is 'delivered' or 'returned'.
  /// Returns null when nothing was sent on purpose (auto-email off, email not
  /// set up, or the customer has no consent / address), so callers stay quiet.
  static Future<EmailResult?> autoFinal(int jobId, String kind,
      {Map<String, String> extra = const {}}) async {
    if (!_db.flag('email_auto_final') || !configured) return null;
    try {
      final d = await _db.jobDetail(jobId);
      if (d == null || !canEmail(d.customer)) return null;
      return notify(d, kind, extra: extra);
    } catch (e) {
      return EmailResult(false, 'Email was not sent: $e');
    }
  }

  static Future<EmailResult> send({
    required Customer customer,
    required String subject,
    required String text,
    List<int>? attachment,
    String? attachmentName,
  }) async {
    if (!customer.emailConsent) {
      return EmailResult(false, 'Customer has not given consent for emails.');
    }
    if (!isValidGmail(customer.email)) {
      return EmailResult(false,
          'Customer has no valid Gmail address (must be name@gmail.com).');
    }
    if (!configured) {
      return EmailResult(false,
          'Email is not configured. Enable it in Settings > Email (Brevo).');
    }
    final html = '<div style="font-family:Arial,sans-serif;font-size:14px">'
        '${const HtmlEscape().convert(text).replaceAll('\n', '<br>')}</div>';
    final body = <String, Object?>{
      'sender': {
        'name': _db.setting('email_sender_name').isEmpty
            ? _db.setting('shop_name')
            : _db.setting('email_sender_name'),
        'email': cleanEmail(_db.setting('email_sender')),
      },
      'to': [
        {'email': customer.email.trim(), 'name': customer.name}
      ],
      'subject': subject,
      'htmlContent': html,
      'textContent': text,
      if (attachment != null)
        'attachment': [
          {
            'name': attachmentName ?? 'receipt.pdf',
            'content': base64Encode(attachment),
          }
        ],
    };
    try {
      final res = await http
          .post(Uri.parse(_endpoint),
              headers: {
                'api-key': _db.setting('brevo_api_key').trim(),
                'content-type': 'application/json',
                'accept': 'application/json',
              },
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 30));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return EmailResult(true, 'Email sent to ${customer.email}.');
      }
      String err = res.body;
      try {
        err = (jsonDecode(res.body)['message'] ?? res.body).toString();
      } catch (_) {}
      return EmailResult(false, 'Brevo error (${res.statusCode}): $err');
    } catch (e) {
      return EmailResult(false, 'No internet connection or request failed: $e');
    }
  }
}
