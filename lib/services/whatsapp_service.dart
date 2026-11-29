import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'package:path/path.dart' as p;

import '../db/app_db.dart';
import '../models/models.dart';
import 'pdf_service.dart';
import '../widgets/common.dart' show toast;
import 'email_service.dart';

class WaResult {
  final bool ok;
  final String message;
  WaResult(this.ok, this.message);
}

/// WhatsApp messages to the customer when a device is READY or DELIVERED.
///
/// Two modes (Settings > Email & WhatsApp):
///  - Open WhatsApp (default, free, no account): WhatsApp opens with the
///    customer's chat and the message already typed. Press Enter to send.
///  - Fully automatic: sent in the background through the WhatsApp Business
///    Cloud API (needs a Meta access token + phone number ID).
class WhatsAppService {
  static final _db = AppDb.instance;

  static bool get enabled => _db.flag('wa_enabled');
  static bool get apiMode => _db.flag('wa_api');

  /// Digits only with country code, e.g. 98475222 -> 96898475222.
  /// Returns null when the number cannot be a phone number.
  static String? normalizePhone(String raw) {
    var d = raw.replaceAll(RegExp(r'[^0-9+]'), '');
    if (d.isEmpty) return null;
    if (d.startsWith('+')) {
      d = d.substring(1);
    } else if (d.startsWith('00')) {
      d = d.substring(2);
    } else {
      final cc = _db.setting('wa_country_code').replaceAll(RegExp(r'\D'), '');
      if (d.startsWith('0')) d = d.substring(1);
      if (cc.isNotEmpty && !(d.startsWith(cc) && d.length > 10)) d = cc + d;
    }
    d = d.replaceAll('+', '');
    if (d.length < 8 || d.length > 15) return null;
    return d;
  }

  /// Drops every line of a message template that talks about money
  /// ({balance}, {total}, {bill}, {fee}, {refund}), so customers never get
  /// bill / price details on WhatsApp - even from older saved templates.
  static String _withoutMoney(String tpl) {
    final money = RegExp(r'\{(balance|total|bill|fee|refund)\}');
    final lines = tpl.split('\n').where((l) => !money.hasMatch(l)).toList();
    return lines.join('\n').trim();
  }

  static String message(JobDetail d, String kind) =>
      EmailService.render(_withoutMoney(_db.setting('wa_msg_$kind')), d);

  /// kind: 'ready' | 'delivered'
  ///
  /// For 'ready', [attachBill] decides how the bill is handled (same idea as
  /// the email):
  ///  - true  -> the bill (cashier bill of [billPayment], else the final
  ///             invoice) is sent as a PDF
  ///  - false -> no file; the message has no bill text either way
  ///  - null  -> no bill section
  static Future<WaResult> notify(JobDetail d, String kind,
      {bool? attachBill, Payment? billPayment}) async {
    if (!enabled) {
      return WaResult(false,
          'WhatsApp is turned off. Enable it in Settings > Email & WhatsApp.');
    }
    final phone = normalizePhone(d.customer.phone);
    if (phone == null) {
      return WaResult(false, '${d.customer.name} has no valid phone number for WhatsApp.');
    }
    try {
      // The WhatsApp text never mentions the bill, total, balance or any price.
      final tpl = _withoutMoney(_db.setting('wa_msg_$kind'));
      const ex = <String, String>{};
      List<int>? pdf;
      String? pdfName;
      if (kind == 'ready' && attachBill == true) {
        // Only the PDF is sent (when explicitly chosen) - no amounts in the text.
        if (billPayment != null) {
          pdf = await ReceiptPdf.cashier(d, billPayment);
          pdfName = '${billPayment.billNo}.pdf';
        } else {
          final inv = await _db.ensureInvoice(d.job.id!);
          pdf = await ReceiptPdf.invoice(d, inv.receiptNo);
          pdfName = '${inv.receiptNo}.pdf';
        }
      }
      final text = EmailService.render(tpl, d, ex);
      return sendRaw(phone, text, kind: kind, pdf: pdf, pdfName: pdfName, params: [
        d.customer.name,
        d.job.deviceTitle,
        d.job.jobNo,
        _db.setting('shop_name'),
      ]);
    } catch (e) {
      return WaResult(false, 'WhatsApp message was not sent - could not prepare it: $e');
    }
  }

  /// Browser mode cannot attach a file by itself: the bill PDF is saved and
  /// its folder is opened with the file selected, ready to drag into the chat.
  static Future<void> _revealPdf(List<int> pdf, String name) async {
    try {
      final base = _db.dataFolder;
      final dir = Directory(p.join(base.isEmpty ? Directory.systemTemp.path : base, 'Receipts'));
      await dir.create(recursive: true);
      final f = File(p.join(dir.path, name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')));
      await f.writeAsBytes(pdf);
      if (Platform.isWindows) await Process.run('explorer.exe', ['/select,${f.path}']);
    } catch (_) {}
  }

  static Future<WaResult> sendRaw(String phone, String text,
      {String kind = '',
      List<String> params = const [],
      List<int>? pdf,
      String? pdfName}) async {
    if (apiMode) return _sendApi(phone, text, kind, params, pdf, pdfName);
    if (pdf != null) await _revealPdf(pdf, pdfName ?? 'bill.pdf');
    final r = await _openChat(phone, text);
    if (r.ok && pdf != null) {
      return WaResult(true,
          '${r.message} The bill PDF was saved - drag it into the chat to attach it.');
    }
    return r;
  }

  static Process? _enterProc;

  /// Waits for the WhatsApp tab/window, gives the page a few seconds to load,
  /// then presses Enter so the typed message is sent. Hidden PowerShell helper.
  static Future<void> _autoEnter() async {
    if (!Platform.isWindows) return;
    try {
      _enterProc?.kill();
      final delay = int.tryParse(_db.setting('wa_enter_delay').trim()) ?? 8;
      final script = File(p.join(Directory.systemTemp.path, 'technia_wa_enter.ps1'));
      await script.writeAsString(r'''
param([int]$delay, [int]$appPid, [int]$back)
Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class WaW {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, int flags, int extra);
  public static void Front(IntPtr h) {
    if (IsIconic(h)) ShowWindow(h, 9);
    keybd_event(0x12, 0, 0, 0);      // Alt down/up lets Windows allow the focus change
    keybd_event(0x12, 0, 2, 0);
    SetForegroundWindow(h);
  }
  public static IntPtr Find(string part) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => {
      if (!IsWindowVisible(h)) return true;
      var sb = new StringBuilder(256);
      GetWindowText(h, sb, 256);
      if (sb.ToString().IndexOf(part, StringComparison.OrdinalIgnoreCase) >= 0) { found = h; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
"@
$app = [IntPtr]::Zero
try { $app = (Get-Process -Id $appPid -ErrorAction Stop).MainWindowHandle } catch {}
if ($app -eq [IntPtr]::Zero) { $app = [WaW]::GetForegroundWindow() }
$end = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $end) {
  $h = [WaW]::Find('WhatsApp')
  if ($h -ne [IntPtr]::Zero) {
    Start-Sleep -Seconds $delay
    [void][WaW]::SetForegroundWindow($h)
    Start-Sleep -Milliseconds 400
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    if ($back -eq 1 -and $app -ne [IntPtr]::Zero) {
      Start-Sleep -Seconds 3       # let WhatsApp finish sending
      [WaW]::Front($app)
    }
    break
  }
  Start-Sleep -Milliseconds 300
}
''');
      _enterProc = await Process.start('powershell', [
        '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass',
        '-File', script.path, '$delay', '$pid',
        _db.flag('wa_return_to_app') ? '1' : '0'
      ]);
    } catch (_) {}
  }

  static Future<WaResult> _openChat(String phone, String text) async {
    final enc = Uri.encodeComponent(text);
    // Opens the chat directly in WhatsApp Web with the text already typed.
    final web = 'https://web.whatsapp.com/send?phone=$phone&text=$enc';
    final app = 'whatsapp://send?phone=$phone&text=$enc';
    final exe = _db.setting('wa_app_path').trim();
    final isExe = exe.toLowerCase().endsWith('.exe') && File(exe).existsSync();
    final exeIsWhatsApp = exe.toLowerCase().contains('whatsapp');
    try {
      // 1) your own program, only if it is a real .exe (a .lnk shortcut cannot
      //    be started with a message, so it is ignored)
      if (isExe) {
        try {
          await Process.start(exe, [exeIsWhatsApp ? app : web],
              mode: ProcessStartMode.detached);
          if (_db.flag('wa_auto_enter')) await _autoEnter();
          return WaResult(true, _db.flag('wa_auto_enter') ? 'WhatsApp opened - the message is sent automatically.' : 'WhatsApp opened with the message - press Enter to send.');
        } catch (_) {/* fall through to the default */}
      }
      // 2) Windows default: WhatsApp desktop app, or the browser (WhatsApp Web)
      final url = _db.flag('wa_use_web') || _db.flag('wa_auto_enter') || (exe.isNotEmpty && !isExe)
          ? web
          : app;
      if (Platform.isWindows) {
        await Process.run('explorer.exe', [url]); // exit code is always 1
      } else if (Platform.isMacOS) {
        await Process.run('open', [url]);
      } else {
        await Process.run('xdg-open', [url]);
      }
      if (_db.flag('wa_auto_enter')) await _autoEnter();
      return WaResult(
          true,
          _db.flag('wa_auto_enter')
              ? 'WhatsApp opened - the message is sent automatically in a few seconds.'
              : 'WhatsApp opened with the message - press Enter to send.');
    } catch (e) {
      return WaResult(false, 'Could not open WhatsApp: $e');
    }
  }

  static Future<WaResult> _sendApi(String phone, String text, String kind,
      List<String> params, List<int>? pdf, String? pdfName) async {
    final token = _db.setting('wa_token').trim();
    final id = _db.setting('wa_phone_id').trim();
    if (token.isEmpty || id.isEmpty) {
      return WaResult(false,
          'WhatsApp API is not set up. Add the access token and phone number ID in Settings.');
    }
    final tpl = kind.isEmpty ? '' : _db.setting('wa_tpl_$kind').trim();
    if (pdf != null && tpl.isEmpty) {
      return _sendDocument(phone, id, token, pdf, pdfName ?? 'bill.pdf', text);
    }
    final body = <String, Object?>{
      'messaging_product': 'whatsapp',
      'to': phone,
      if (tpl.isNotEmpty) ...{
        // Approved template (needed to message a customer first).
        // Variables {{1}} name, {{2}} device, {{3}} job, {{4}} shop.
        'type': 'template',
        'template': {
          'name': tpl,
          'language': {
            'code': _db.setting('wa_tpl_lang').trim().isEmpty
                ? 'en'
                : _db.setting('wa_tpl_lang').trim()
          },
          if (params.isNotEmpty)
            'components': [
              {
                'type': 'body',
                'parameters': [
                  for (final v in params) {'type': 'text', 'text': v}
                ]
              }
            ],
        },
      } else ...{
        'type': 'text',
        'text': {'preview_url': false, 'body': text},
      },
    };
    try {
      final res = await http
          .post(Uri.parse('https://graph.facebook.com/v20.0/$id/messages'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 30));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        if (pdf != null) {
          // template sent; the bill goes as a separate document message
          final dr = await _sendDocument(phone, id, token, pdf, pdfName ?? 'bill.pdf', '');
          if (!dr.ok) return dr;
        }
        return WaResult(true, 'WhatsApp message sent to +$phone.');
      }
      var err = res.body;
      try {
        err = (jsonDecode(res.body)['error']['message'] ?? res.body).toString();
      } catch (_) {}
      return WaResult(false, 'WhatsApp error (${res.statusCode}): $err');
    } catch (e) {
      return WaResult(false, 'No internet connection or request failed: $e');
    }
  }

  static Future<WaResult> _sendDocument(String phone, String id, String token,
      List<int> pdf, String name, String caption) async {
    try {
      final up = http.MultipartRequest(
          'POST', Uri.parse('https://graph.facebook.com/v20.0/$id/media'))
        ..headers['Authorization'] = 'Bearer $token'
        ..fields['messaging_product'] = 'whatsapp'
        ..fields['type'] = 'application/pdf'
        ..files.add(http.MultipartFile.fromBytes('file', pdf, filename: name));
      final upRes = await http.Response.fromStream(
          await up.send().timeout(const Duration(seconds: 60)));
      if (upRes.statusCode < 200 || upRes.statusCode >= 300) {
        return WaResult(false, 'WhatsApp upload error (${upRes.statusCode}): ${upRes.body}');
      }
      final mediaId = jsonDecode(upRes.body)['id'];
      final res = await http
          .post(Uri.parse('https://graph.facebook.com/v20.0/$id/messages'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'messaging_product': 'whatsapp',
                'to': phone,
                'type': 'document',
                'document': {
                  'id': mediaId,
                  'filename': name,
                  if (caption.isNotEmpty) 'caption': caption,
                },
              }))
          .timeout(const Duration(seconds: 30));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return WaResult(true, 'WhatsApp message with the bill sent to +$phone.');
      }
      return WaResult(false, 'WhatsApp error (${res.statusCode}): ${res.body}');
    } catch (e) {
      return WaResult(false, 'No internet connection or request failed: $e');
    }
  }

  /// Called automatically when a job becomes Ready / Delivered. Quiet when
  /// WhatsApp or that automatic message is switched off.
  static Future<void> auto(BuildContext context, int jobId, String kind) async {
    if (!enabled || !_db.flag('wa_auto_$kind')) return;
    try {
      final d = await _db.jobDetail(jobId);
      if (d == null) return;
      final res = await notify(d, kind, attachBill: kind == 'ready' ? false : null);
      if (context.mounted) toast(context, res.message, error: !res.ok);
    } catch (e) {
      if (context.mounted) toast(context, 'WhatsApp message failed: $e', error: true);
    }
  }
}
