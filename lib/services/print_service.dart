import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';

import '../db/app_db.dart';
import '../models/models.dart';
import 'pdf_service.dart';

/// A receipt that can be previewed, printed, exported and reprinted.
class ReceiptDoc {
  final String title;
  final String fileName;
  final String paper; // A4 | 80mm | 58mm
  final int? receiptId;
  /// maintenance (first receipt) | invoice | cashier (final bill) | '' (other)
  final String kind;
  final Future<Uint8List> Function() build;
  ReceiptDoc(
      {required this.title,
      required this.fileName,
      required this.paper,
      required this.build,
      this.kind = '',
      this.receiptId});

  /// Small device sticker for a job (printed on the sticker / receipt printer).
  factory ReceiptDoc.sticker(JobDetail d) => ReceiptDoc(
      title: 'Sticker ${d.job.receiptNo}',
      fileName: d.job.jobNo, // SR-2026-0001
      paper: 'sticker',
      build: () => ReceiptPdf.sticker(d));

  /// Builds the right document for a stored receipt record.
  static Future<ReceiptDoc?> fromRecord(ReceiptRecord r) async {
    final db = AppDb.instance;
    final d = await db.jobDetail(r.jobId);
    if (d == null) return null;
    switch (r.type) {
      case 'maintenance':
        return ReceiptDoc(
            title: 'Maintenance Receipt ${r.receiptNo}',
            fileName: r.receiptNo,
            paper: db.setting('maint_paper'),
            kind: 'maintenance',
            receiptId: r.id,
            build: () => ReceiptPdf.maintenance(d));
      case 'invoice':
        return ReceiptDoc(
            title: 'Invoice ${r.receiptNo}',
            fileName: r.receiptNo,
            paper: 'A4',
            kind: 'invoice',
            receiptId: r.id,
            build: () => ReceiptPdf.invoice(d, r.receiptNo));
      default:
        final pay = d.payments.firstWhere((x) => x.id == r.paymentId,
            orElse: () => d.payments.last);
        return ReceiptDoc(
            title: 'Cashier Receipt ${r.receiptNo}',
            fileName: r.receiptNo,
            paper: db.setting('cashier_paper'),
            kind: 'cashier',
            receiptId: r.id,
            build: () => ReceiptPdf.cashier(d, pay));
    }
  }
}

class PrintService {
  static final _db = AppDb.instance;

  static Future<List<Printer>> printers() async {
    try {
      return await Printing.listPrinters();
    } catch (_) {
      return [];
    }
  }

  /// Navigator of the app (kept for `navigatorKey: PrintService.navKey`).
  static final navKey = GlobalKey<NavigatorState>();

  /// Path of the PDF last saved (null when the last print went to a printer).
  static String? lastSavedPath;

  static bool _isPdfPrinter(String name) => name.toLowerCase().contains('pdf');

  /// While Windows' own "Save Print Output As" window (Microsoft Print to PDF)
  /// is open, types the file name into it (e.g. RCP-0002.pdf) so you only
  /// press Enter. Runs a small hidden PowerShell helper; it does nothing when
  /// that window never appears (real printers) and is stopped afterwards.
  static Process? _fillerProc;

  static Future<Process?> _startNameFiller(String fileName) async {
    if (!Platform.isWindows) return null;
    try {
      final safe = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final script = File(p.join(Directory.systemTemp.path, 'technia_fill_name.ps1'));
      await script.writeAsString(r'''
param([string]$name)
$log = Join-Path $env:TEMP 'technia_fill_name.log'
try {
"start '$name' $(Get-Date)" | Out-File $log
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public class W32 {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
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
$full = $name + '.pdf'
$end = (Get-Date).AddSeconds(120)
while ((Get-Date) -lt $end) {
  $h = [W32]::Find('Save Print Output')
  if ($h -ne [IntPtr]::Zero) {
    "found window $h" | Out-File $log -Append
    Start-Sleep -Milliseconds 700
    $done = $false
    try {
      $AE = [System.Windows.Automation.AutomationElement]
      $root = $AE::FromHandle($h)
      $c1 = New-Object System.Windows.Automation.PropertyCondition($AE::AutomationIdProperty, '1001')
      $c2 = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, [System.Windows.Automation.ControlType]::Edit)
      $edit = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $c1)
      if ($edit -eq $null) { $edit = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $c2) }
      if ($edit -ne $null) {
        $vp = $edit.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
        $vp.SetValue($full)
        $done = $true
        "filled via UIA" | Out-File $log -Append
      } else { "UIA: edit not found" | Out-File $log -Append }
    } catch { "UIA error: $_" | Out-File $log -Append }
    if (-not $done) {
      [void][W32]::SetForegroundWindow($h)
      Start-Sleep -Milliseconds 300
      $t = [regex]::Replace($full, '[+^%~(){}\[\]]', '{$0}')
      [System.Windows.Forms.SendKeys]::SendWait('^a')
      [System.Windows.Forms.SendKeys]::SendWait($t)
      "filled via SendKeys" | Out-File $log -Append
    }
    break
  }
  Start-Sleep -Milliseconds 200
}
"end $(Get-Date)" | Out-File $log -Append
} catch { "FATAL: $_" | Out-File $log -Append }
''');
      return await Process.start('powershell', [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        script.path,
        safe
      ]);
    } catch (e) {
      try {
        File(p.join(Directory.systemTemp.path, 'technia_fill_name_dart.log'))
            .writeAsStringSync('could not start helper: $e');
      } catch (_) {}
      return null;
    }
  }

  static String _printerFor(ReceiptDoc doc) {
    if (doc.paper == 'sticker') return _db.setting('sticker_printer_name');
    // 3 separate printers: sticker / first receipt / final bill.
    if (doc.kind == 'maintenance') return _db.setting('printer_name');
    if (doc.kind == 'invoice' || doc.kind == 'cashier') {
      final bill = _db.setting('cashier_printer_name');
      return bill.isNotEmpty ? bill : _db.setting('printer_name');
    }
    final cash = isRoll(doc.paper);
    final n = cash
        ? (_db.setting('cashier_printer_name').isNotEmpty
            ? _db.setting('cashier_printer_name')
            : _db.setting('printer_name'))
        : _db.setting('printer_name');
    return n;
  }

  /// Prints straight to the configured printer; falls back to the native
  /// Windows print dialog when no printer is configured.
  static Future<bool> print(ReceiptDoc doc) async {
    final bytes = await doc.build();
    final fmt = formatForPaper(doc.paper);
    final name = _printerFor(doc);
    bool ok = false;
    lastSavedPath = null;
    // Windows' own Print Setup / Save-As windows are used; the file name is
    // typed into the Save-As window for you (just press Enter).
    _fillerProc?.kill(); // stop a helper left from an earlier print
    final filler = (name.isEmpty || _isPdfPrinter(name))
        ? await _startNameFiller(doc.fileName)
        : null;
    _fillerProc = filler;
    try {
    if (name.isNotEmpty) {
      final list = await printers();
      final match = list.where((x) => x.name == name);
      if (match.isNotEmpty) {
        ok = await Printing.directPrintPdf(
            printer: match.first, onLayout: (_) async => bytes, format: fmt, name: doc.fileName);
      }
    }
    if (!ok) {
      ok = await Printing.layoutPdf(
          onLayout: (_) async => bytes, name: doc.fileName, format: fmt);
    }
    } finally {
      // The Save-As window can appear after layoutPdf returns, so the helper
      // is NOT stopped here; it ends by itself (fills the name or times out).
    }
    if (ok && doc.receiptId != null) await _db.markPrinted(doc.receiptId!);
    return ok;
  }

  /// Prints a job sticker. With "Show preview" on (Settings > Device sticker)
  /// the preview window opens first; otherwise it goes straight to print.
  static Future<void> printSticker(BuildContext context, JobDetail d) async {
    final doc = ReceiptDoc.sticker(d);
    if (_db.flag('sticker_preview')) {
      await showReceiptPreview(context, doc);
    } else {
      final ok = await print(doc);
      if (context.mounted && ok) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Sticker sent to printer')));
      }
    }
  }

  /// Opens the native Windows print dialog (choose any printer).
  static Future<bool> printWithDialog(ReceiptDoc doc) async {
    final bytes = await doc.build();
    final ok = await Printing.layoutPdf(
        onLayout: (_) async => bytes,
        name: doc.fileName,
        format: formatForPaper(doc.paper));
    if (ok && doc.receiptId != null) await _db.markPrinted(doc.receiptId!);
    return ok;
  }

  /// Saves a PDF; asks for a location, falling back to Documents/TECHNIA.
  static Future<String?> exportPdf(ReceiptDoc doc) async {
    final bytes = await doc.build();
    String? path;
    try {
      path = await FilePicker.platform.saveFile(
          dialogTitle: 'Save PDF',
          fileName: '${doc.fileName}.pdf',
          type: FileType.custom,
          allowedExtensions: ['pdf']);
    } catch (_) {}
    if (path == null) return null;
    if (!path.toLowerCase().endsWith('.pdf')) path = '$path.pdf';
    await File(path).writeAsBytes(bytes);
    return path;
  }

  static Future<String> exportToDefaultFolder(ReceiptDoc doc) async {
    final bytes = await doc.build();
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'TECHNIA', 'Receipts'));
    await dir.create(recursive: true);
    final f = File(p.join(dir.path, '${doc.fileName}.pdf'));
    await f.writeAsBytes(bytes);
    return f.path;
  }
}

/// Full print preview dialog with Print / Save PDF buttons.
Future<void> showReceiptPreview(BuildContext context, ReceiptDoc doc) async {
  await showDialog(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: isRoll(doc.paper) ? 520 : (doc.paper == 'A5' ? 640 : 820),
        height: 720,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
              child: Row(
                children: [
                  Expanded(
                      child: Text(doc.title,
                          style: Theme.of(ctx).textTheme.titleMedium)),
                  FilledButton.icon(
                    icon: const Icon(Icons.print),
                    label: const Text('Print'),
                    onPressed: () async {
                      final ok = await PrintService.print(doc);
                      if (ctx.mounted && ok) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Sent to printer')));
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.picture_as_pdf),
                    label: const Text('Save PDF'),
                    onPressed: () async {
                      final path = await PrintService.exportPdf(doc);
                      if (path != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Saved: $path')));
                      }
                    },
                  ),
                  IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close)),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: PdfPreview(
                build: (_) => doc.build(),
                pageFormats: {doc.paper: formatForPaper(doc.paper)},
                initialPageFormat: formatForPaper(doc.paper),
                canChangePageFormat: false,
                canChangeOrientation: false,
                canDebug: false,
                useActions: false,
                allowPrinting: false,
                allowSharing: false,
                maxPageWidth: isRoll(doc.paper) ? 340 : (doc.paper == 'A5' ? 480 : 700),
                pdfFileName: '${doc.fileName}.pdf',
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
