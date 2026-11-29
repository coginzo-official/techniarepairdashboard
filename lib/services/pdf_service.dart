import 'dart:io';
import 'dart:typed_data';

import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../db/app_db.dart';
import '../models/models.dart';

class PdfFonts {
  static late pw.Font reg, bold, arReg, arBold;
  static bool _ok = false;

  static Future<void> ensure() async {
    if (_ok) return;
    Future<pw.Font> l(String f) async =>
        pw.Font.ttf(await rootBundle.load('assets/fonts/$f'));
    reg = await l('NotoSans-Regular.ttf');
    bold = await l('NotoSans-Bold.ttf');
    arReg = await l('NotoSansArabic-Regular.ttf');
    arBold = await l('NotoSansArabic-Bold.ttf');
    _ok = true;
  }

  static pw.ThemeData theme() => pw.ThemeData.withFont(
      base: reg, bold: bold, fontFallback: [reg, arReg]);
}

class _Lang {
  final bool en;
  final bool ar;
  _Lang(this.en, this.ar);
  factory _Lang.from(String s) =>
      _Lang(s != 'arabic', s == 'arabic' || s == 'bilingual');
}

final _dtFmt = DateFormat('dd-MM-yyyy hh:mm a');
final _dFmt = DateFormat('dd-MM-yyyy');

bool _hasArabic(String s) => RegExp(r'[؀-ۿ]').hasMatch(s);

pw.Widget _t(String s,
    {double size = 10,
    bool bold = false,
    PdfColor color = PdfColors.black,
    pw.TextAlign? align}) {
  final ar = _hasArabic(s);
  return pw.Text(
    s,
    textAlign: align ?? (ar ? pw.TextAlign.right : pw.TextAlign.left),
    textDirection: ar ? pw.TextDirection.rtl : pw.TextDirection.ltr,
    style: pw.TextStyle(
      font: ar ? (bold ? PdfFonts.arBold : PdfFonts.arReg) : (bold ? PdfFonts.bold : PdfFonts.reg),
      fontSize: size,
      color: color,
    ),
  );
}

/// Roll width in mm for a cashier paper value (58mm | 80mm | roll_custom).
double cashierWidthMm(String paper) {
  if (paper == '58mm') return 58;
  if (paper == 'roll_custom') {
    final w = double.tryParse(AppDb.instance.setting('cashier_custom_w')) ?? 72;
    return w.clamp(30, 120).toDouble();
  }
  return 80;
}

/// Layout scale factor for the cashier slip (1.0 = 80mm).
double cashierScale(String paper) {
  if (paper == '58mm') return 0.78;
  if (paper == '80mm') return 1.0;
  return (cashierWidthMm(paper) / 80).clamp(0.6, 1.3).toDouble();
}

PdfPageFormat cashierFormat(String paper) {
  final w = cashierWidthMm(paper);
  final narrow = w <= 62;
  return PdfPageFormat(w * PdfPageFormat.mm, double.infinity,
      marginAll: (narrow ? 2 : 3) * PdfPageFormat.mm);
}

PdfPageFormat customPageFormat() {
  final db = AppDb.instance;
  final w = (double.tryParse(db.setting('maint_custom_w')) ?? 210).clamp(50, 600).toDouble();
  final h = (double.tryParse(db.setting('maint_custom_h')) ?? 148).clamp(50, 900).toDouble();
  return PdfPageFormat(w * PdfPageFormat.mm, h * PdfPageFormat.mm,
      marginAll: 6 * PdfPageFormat.mm);
}

/// Device sticker (label) size from Settings, in mm.
PdfPageFormat stickerFormat() {
  final db = AppDb.instance;
  final w = (double.tryParse(db.setting('sticker_w')) ?? 50).clamp(25, 120).toDouble();
  final h = (double.tryParse(db.setting('sticker_h')) ?? 25).clamp(15, 120).toDouble();
  return PdfPageFormat(w * PdfPageFormat.mm, h * PdfPageFormat.mm,
      marginAll: 1.5 * PdfPageFormat.mm);
}

PdfPageFormat formatForPaper(String paper) {
  if (paper == 'sticker') return stickerFormat();
  if (isRoll(paper)) return cashierFormat(paper);
  if (paper == 'custom') return customPageFormat();
  if (paper == 'A5') return PdfPageFormat.a5;
  return PdfPageFormat.a4;
}

bool isRoll(String paper) =>
    paper == '80mm' || paper == '58mm' || paper == 'roll_custom';

class ReceiptPdf {
  static final _db = AppDb.instance;

  // ---------------------------------------------------------------- sticker
  /// Small device sticker. Which lines show, their font sizes, the label text
  /// and the date format all come from Settings > Device sticker.
  /// Every line is shrunk to fit the label width.
  static Future<Uint8List> sticker(JobDetail d) async {
    await PdfFonts.ensure();
    final j = d.job;
    final fmt = stickerFormat();
    bool on(String k) => _db.flag(k);
    double sz(String k, double def) =>
        (double.tryParse(_db.setting(k)) ?? def).clamp(5, 60).toDouble();
    final upper = on('sticker_upper');
    String cs(String t) => upper ? t.toUpperCase() : t;

    final prefix = _db.setting('receipt_prefix');
    var rn = j.receiptNo;
    if (prefix.isNotEmpty && rn.startsWith(prefix)) rn = rn.substring(prefix.length);
    rn = rn.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    String date;
    try {
      date = DateFormat(_db.setting('sticker_date_fmt')).format(j.receivedAt);
    } catch (_) {
      date = DateFormat('dd.MM.yyyy').format(j.receivedAt);
    }
    final label = _db.setting('sticker_label');
    final line1 = [
      if (on('sticker_show_rn')) '$label $rn'.trim(),
      if (on('sticker_show_date')) date,
    ].join('   ');

    final maxLen = (int.tryParse(_db.setting('sticker_problem_len')) ?? 24).clamp(5, 80);
    var prob = j.problem.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (prob.length > maxLen) prob = prob.substring(0, maxLen).trim();
    final brand = (j.brand.trim().isNotEmpty ? j.brand : j.deviceType).trim();
    final line3 = [
      if (on('sticker_show_device') && brand.isNotEmpty) cs(brand),
      if (on('sticker_show_problem') && prob.isNotEmpty) cs(prob),
    ].join(' - ');
    final line2 = on('sticker_show_name') ? cs(d.customer.name.trim()) : '';
    final line4 = on('sticker_show_phone') ? d.customer.phone.trim() : '';

    pw.Widget row(String text, double size, int flex) => pw.Expanded(
          flex: flex,
          child: pw.Row(children: [
            pw.Expanded(
              child: pw.FittedBox(
                fit: pw.BoxFit.scaleDown,
                alignment: pw.Alignment.centerLeft,
                child: pw.Text(text,
                    maxLines: 1,
                    style: pw.TextStyle(fontSize: size, fontWeight: pw.FontWeight.bold)),
              ),
            ),
          ]),
        );

    final barcode = on('sticker_show_barcode') && j.receiptNo.trim().isNotEmpty
        ? pw.Expanded(
            flex: 4,
            child: pw.Padding(
              padding: const pw.EdgeInsets.only(top: 1.5),
              child: pw.LayoutBuilder(
                builder: (ctx, c) => pw.BarcodeWidget(
                    barcode: Barcode.code128(),
                    data: j.receiptNo.trim(),
                    drawText: false,
                    width: c!.maxWidth,
                    height: c.maxHeight),
              ),
            ),
          )
        : null;

    final rows = <pw.Widget>[
      if (line1.isNotEmpty) row(line1, sz('sticker_font_rn', 12), 3),
      if (line2.isNotEmpty) row(line2, sz('sticker_font_name', 20), 5),
      if (line3.isNotEmpty) row(line3, sz('sticker_font_info', 11), 3),
      if (line4.isNotEmpty) row(line4, sz('sticker_font_info', 11), 3),
      if (barcode != null) barcode,
    ];

    final doc = pw.Document(theme: PdfFonts.theme());
    doc.addPage(pw.Page(
      pageFormat: fmt,
      margin: pw.EdgeInsets.all(1.5 * PdfPageFormat.mm),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: rows.isEmpty ? [pw.SizedBox()] : rows,
      ),
    ));
    return doc.save();
  }

  // ---------------------------------------------------------------- shared
  static Future<pw.ImageProvider?> _logo() async {
    try {
      final path = _db.setting('shop_logo_path');
      Uint8List bytes;
      if (path.isNotEmpty && File(path).existsSync()) {
        bytes = await File(path).readAsBytes();
      } else {
        bytes = (await rootBundle.load('assets/images/logo.png'))
            .buffer
            .asUint8List();
      }
      return pw.MemoryImage(bytes);
    } catch (_) {
      return null;
    }
  }

  static pw.Widget _header(pw.ImageProvider? logo, {double logoSize = 56}) {
    final nameAr = _db.setting('shop_name_ar');
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        if (logo != null)
          pw.Container(
              width: logoSize,
              height: logoSize,
              margin: const pw.EdgeInsets.only(right: 12),
              child: pw.Image(logo)),
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              _t(_db.setting('shop_name'),
                  size: 20, bold: true, color: PdfColor.fromInt(0xFF1565C0)),
              if (nameAr.isNotEmpty) _t(nameAr, size: 14, bold: true),
            ],
          ),
        ),
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            _t(_db.setting('shop_address'),
                size: 10, align: pw.TextAlign.right),
            _t('Ph: ${_db.setting('shop_phone')}',
                size: 10, align: pw.TextAlign.right),
            if (_db.setting('shop_email').isNotEmpty)
              _t(_db.setting('shop_email'),
                  size: 10, align: pw.TextAlign.right),
          ],
        ),
      ],
    );
  }

  static pw.Widget _titleBar(String en, String ar, _Lang l) {
    return pw.Container(
      width: double.infinity,
      color: PdfColor.fromInt(0xFFE8F0FE),
      padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          if (l.en) _t(en, size: 18, bold: true) else pw.SizedBox(),
          if (l.ar) _t(ar, size: 18, bold: true) else pw.SizedBox(),
        ],
      ),
    );
  }

  static pw.Widget _row(String enL, String arL, String value, _Lang l,
      {double size = 11, bool boldValue = false}) {
    pw.Widget label(String s, pw.TextAlign a) =>
        _t(s, size: size - 1, bold: true, color: PdfColors.grey800, align: a);
    final val = _t(value.isEmpty ? '-' : value,
        size: size,
        bold: boldValue,
        align: (!l.en && l.ar) ? pw.TextAlign.right : null);
    pw.Widget body;
    if (l.en && l.ar) {
      body = pw.Row(children: [
        pw.Expanded(flex: 3, child: label(enL, pw.TextAlign.left)),
        pw.Expanded(flex: 6, child: val),
        pw.Expanded(flex: 3, child: label(arL, pw.TextAlign.right)),
      ]);
    } else if (l.en) {
      body = pw.Row(children: [
        pw.Expanded(flex: 3, child: label(enL, pw.TextAlign.left)),
        pw.Expanded(flex: 9, child: val),
      ]);
    } else {
      body = pw.Row(children: [
        pw.Expanded(flex: 9, child: val),
        pw.Expanded(flex: 3, child: label(arL, pw.TextAlign.right)),
      ]);
    }
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      decoration: const pw.BoxDecoration(
          border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.grey400, width: 0.5))),
      child: body,
    );
  }

  static pw.Widget _qr(String data, double size) => pw.BarcodeWidget(
      barcode: Barcode.qrCode(), data: data, width: size, height: size);

  // ------------------------------------------------ per-customer UPI QR
  /// True when a UPI payment QR should be printed for [amount].
  static bool _showPayQr(double amount) =>
      _db.setting('upi_id').trim().isNotEmpty &&
      _db.setting('show_upi_qr') != '0' &&
      amount > 0.009;

  /// UPI deep link that opens any UPI app with the amount already filled in.
  /// The amount is the customer's own balance for this job, and the note
  /// carries job no. + customer name so the payment is easy to match.
  static String _upiLink(JobDetail d, double amount) {
    final note = '${d.job.jobNo} ${d.customer.name}'.trim();
    return 'upi://pay?pa=${_db.setting('upi_id').trim()}'
        '&pn=${Uri.encodeComponent(_db.setting('shop_name'))}'
        '&am=${amount.toStringAsFixed(2)}&cu=INR'
        '&tn=${Uri.encodeComponent(note)}';
  }

  /// QR + "Scan to pay <amount>" caption + UPI ID.
  static pw.Widget _payQrBlock(JobDetail d, double amount,
      {double size = 90, double fs = 9}) {
    return pw.Column(mainAxisSize: pw.MainAxisSize.min, children: [
      pw.Container(
        padding: const pw.EdgeInsets.all(3),
        decoration: pw.BoxDecoration(
            border: pw.Border.all(width: 0.8),
            borderRadius: pw.BorderRadius.circular(3)),
        child: _qr(_upiLink(d, amount), size),
      ),
      pw.SizedBox(height: 2),
      _t('Scan to pay ${_db.money(amount)}',
          size: fs, bold: true, align: pw.TextAlign.center),
      _t(_db.setting('upi_id').trim(),
          size: fs - 1.5, align: pw.TextAlign.center),
    ]);
  }

  // ------------------------------------------------------ A4 maintenance
  // ------------------------------------------- paper-form style (Technia)
  /// Same layout as the printed maintenance-invoice book: shop name + logo on
  /// top, red receipt number, English label / dotted value / Arabic label rows,
  /// and the Arabic note at the bottom.
  static Future<Uint8List> maintenanceForm(JobDetail d) async {
    await PdfFonts.ensure();
    final j = d.job;
    final logo = await _logo();
    final fmt = formatForPaper(_db.setting('maint_paper'));
    final ink = PdfColor.fromInt(0xFF2B3A9F);
    final red = PdfColor.fromInt(0xFFD81B4A);
    final doc = pw.Document(theme: PdfFonts.theme());
    final nameAr = _db.setting('shop_name_ar');
    final dateOnly = DateFormat('dd/MM/yy');

    pw.Widget line(String en, String ar, String value) => pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 17),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.SizedBox(
                  width: 112,
                  child: _t(en, size: 10.5, bold: true, color: ink)),
              pw.Expanded(
                child: pw.Container(
                  padding: const pw.EdgeInsets.only(bottom: 2, left: 4, right: 4),
                  decoration: pw.BoxDecoration(
                      border: pw.Border(
                          bottom: pw.BorderSide(
                              width: 0.8,
                              color: ink,
                              style: pw.BorderStyle.dotted))),
                  child: _t(value, size: 13, bold: true, color: PdfColors.blue900),
                ),
              ),
              pw.SizedBox(
                  width: 92,
                  child: _t(ar,
                      size: 11,
                      bold: true,
                      color: ink,
                      align: pw.TextAlign.right)),
            ],
          ),
        );

    final noteAr = _db.setting('form_note_ar').trim();
    final noteEn = _db.setting('form_note_en').trim();
    final device = [j.brand, j.model].where((e) => e.trim().isNotEmpty).join(' ');
    // "Apparatus No" on the paper form = serial / IMEI (falls back to model)
    final apparatusNo = j.imei.isNotEmpty ? j.imei : j.model;

    doc.addPage(pw.Page(
      pageFormat: fmt,
      margin: const pw.EdgeInsets.fromLTRB(30, 26, 30, 26),
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                flex: 4,
                child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      _t(_db.setting('shop_name').toUpperCase(),
                          size: 19, bold: true, color: ink),
                      pw.SizedBox(height: 4),
                      _t('Mob.: ${_db.setting('shop_phone')}',
                          size: 10, bold: true, color: ink),
                      pw.SizedBox(height: 6),
                      _t(j.receiptNo.replaceAll(RegExp(r'^[^0-9]*'), ''),
                          size: 24, bold: true, color: red),
                    ]),
              ),
              if (logo != null)
                pw.Container(
                    width: 58, height: 58, child: pw.Image(logo)),
              pw.Expanded(
                flex: 4,
                child: pw.Align(
                  alignment: pw.Alignment.topRight,
                  child: nameAr.isEmpty
                      ? pw.SizedBox()
                      : _t(nameAr,
                          size: 24,
                          bold: true,
                          color: ink,
                          align: pw.TextAlign.right),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Center(child: _t('فاتورة صيانة', size: 17, bold: true, color: ink,
              align: pw.TextAlign.center)),
          pw.Center(
              child: _t('Maintenance Invoice',
                  size: 11, bold: true, color: ink, align: pw.TextAlign.center)),
          pw.SizedBox(height: 26),
          line('Name', 'الاسم', d.customer.name),
          line('Apparatus', 'الجهاز', device.isEmpty ? j.deviceType : device),
          line('Received Date', 'تاريخ الاستلام', dateOnly.format(j.receivedAt)),
          line('Delivery Date', 'تاريخ التسليم',
              j.deliveredAt == null ? '' : dateOnly.format(j.deliveredAt!)),
          line('Appartus No', 'رقم الجهاز', apparatusNo),
          line('Customer Tel.', 'تليفون الزبون', d.customer.phone),
          if (_db.flag('form_extra')) ...[
            line('Problem', 'العطل', j.problem),
            if (j.accessories.isNotEmpty) line('Accessories', 'الملحقات', j.accessories),
            if (d.paid > 0) line('Advance', 'المقدم', _db.money(d.paid)),
          ],
          pw.SizedBox(height: 4),
          pw.Container(height: 1.2, color: ink),
          pw.SizedBox(height: 14),
          if (noteAr.isNotEmpty)
            _t(noteAr, size: 11.5, bold: true, color: ink, align: pw.TextAlign.center),
          if (noteEn.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            _t(noteEn, size: 9, color: ink, align: pw.TextAlign.center),
          ],
        ],
      ),
    ));
    return doc.save();
  }

  static Future<Uint8List> maintenance(JobDetail d) async {
    if (_db.setting('maint_style') != 'detailed') return maintenanceForm(d);
    await PdfFonts.ensure();
    final l = _Lang.from(_db.setting('receipt_lang'));
    final j = d.job;
    final logo = await _logo();
    final doc = pw.Document(theme: PdfFonts.theme());

    final showSig = _db.flag('show_signatures');
    final showTerms = _db.flag('show_terms');
    final showImei = _db.flag('show_imei');
    final showAcc = _db.flag('show_accessories');
    final showQr = _db.flag('show_qr');

    doc.addPage(pw.MultiPage(
      pageFormat: _db.setting('maint_paper') == 'custom' ? customPageFormat() : PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(30),
      build: (ctx) => [
        _header(logo),
        pw.SizedBox(height: 10),
        pw.Divider(thickness: 1.2, color: PdfColor.fromInt(0xFF1565C0)),
        pw.SizedBox(height: 6),
        _titleBar('Maintenance Receipt', 'إيصال صيانة', l),
        pw.SizedBox(height: 12),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(children: [
                _row('Receipt No', 'رقم الإيصال', j.receiptNo, l,
                    size: 13, boldValue: true),
                _row('Job ID', 'رقم العمل', j.jobNo, l),
                _row('Customer', 'اسم العميل', d.customer.name, l),
                _row('Phone', 'الهاتف', d.customer.phone, l),
              ]),
            ),
            if (showQr) ...[
              pw.SizedBox(width: 14),
              pw.Column(children: [
                _qr('${_db.setting('shop_name')}|${j.receiptNo}|${j.jobNo}', 82),
                pw.SizedBox(height: 2),
                _t(j.jobNo, size: 8, align: pw.TextAlign.center),
              ]),
            ],
          ],
        ),
        pw.SizedBox(height: 6),
        _row('Device Type', 'نوع الجهاز', j.deviceType, l),
        _row('Brand', 'الماركة', j.brand, l),
        _row('Model', 'الموديل', j.model, l),
        if (showImei) _row('IMEI / Serial', 'الرقم التسلسلي', j.imei, l),
        _row('Received Date', 'تاريخ الاستلام', _dtFmt.format(j.receivedAt), l),
        _row('Expected Delivery', 'تاريخ التسليم المتوقع',
            j.expectedAt == null ? '' : _dtFmt.format(j.expectedAt!), l),
        if (showAcc) _row('Accessories', 'الملحقات', j.accessories, l),
        _row('Reported Problem', 'العطل المبلغ عنه', j.problem, l),
        if (j.repairCharge > 0)
          _row('Estimated Cost', 'التكلفة التقديرية',
              _db.money(j.repairCharge), l),
        if (d.paid > 0)
          _row('Advance Paid', 'المبلغ المقدم', _db.money(d.paid), l),
        pw.SizedBox(height: 16),
        if (showTerms) ...[
          if (l.en) ...[
            _t('Terms & Conditions', size: 11, bold: true),
            pw.SizedBox(height: 3),
            _t(_db.setting('terms_en'), size: 9, color: PdfColors.grey800),
            pw.SizedBox(height: 8),
          ],
          if (l.ar) ...[
            _t('الشروط والأحكام', size: 11, bold: true,
                align: pw.TextAlign.right),
            pw.SizedBox(height: 3),
            _t(_db.setting('terms_ar'),
                size: 9,
                color: PdfColors.grey800,
                align: pw.TextAlign.right),
          ],
        ],
        if (showSig) ...[
          pw.SizedBox(height: 46),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              _sigBox('Customer Signature', 'توقيع العميل', l),
              _sigBox('Shop Signature', 'توقيع المحل', l),
            ],
          ),
        ],
        pw.SizedBox(height: 18),
        pw.Center(
            child: _t(_db.setting('thanks_msg'),
                size: 10, color: PdfColors.grey700, align: pw.TextAlign.center)),
      ],
    ));
    return doc.save();
  }

  static pw.Widget _sigBox(String en, String ar, _Lang l) => pw.Container(
        width: 190,
        child: pw.Column(children: [
          pw.Container(height: 0.8, color: PdfColors.grey800),
          pw.SizedBox(height: 3),
          if (l.en) _t(en, size: 9, align: pw.TextAlign.center),
          if (l.ar) _t(ar, size: 9, align: pw.TextAlign.center),
        ]),
      );

  // ----------------------------------------------------- 80mm / 58mm bill
  // ------------------------------------------ cashier slip (paper look)
  /// Same look as the printed cashier slip: logo, dotted line, date/time row,
  /// token number + TO CASHIER, big amount in a dashed box with the currency
  /// word, barcode with sideways numbers and the black date bar.
  static Future<Uint8List> cashierSlip(JobDetail d, Payment pay) async {
    await PdfFonts.ensure();
    final paper = _db.setting('cashier_paper');
    final narrow = cashierWidthMm(paper) <= 62;
    final k = cashierScale(paper); // scale relative to 80mm
    final j = d.job;
    final logo = await _logo();
    final seq = await _db.dailySeq(pay);
    final doc = pw.Document(theme: PdfFonts.theme());
    final t = pay.paidAt;
    String two(int n) => n.toString().padLeft(2, '0');
    String pad(int n, int w) => n.toString().padLeft(w, '0');

    final amount = pay.amount % 1 == 0
        ? pay.amount.toStringAsFixed(0)
        : pay.amount.toStringAsFixed(2);
    final idDigits = pad(pay.id ?? 0, 8);
    final phoneDigits = d.customer.phone.replaceAll(RegExp(r'[^0-9]'), '');
    final under = phoneDigits.isEmpty ? '9999999999' : phoneDigits;
    final remaining = round2(j.total - round2(d.payments
        .where((x) => (x.id ?? 0) <= (pay.id ?? 0))
        .fold<double>(0, (s, x) => s + x.amount)));

    pw.Widget dots() => pw.Container(
        margin: const pw.EdgeInsets.symmetric(vertical: 4),
        decoration: const pw.BoxDecoration(
            border: pw.Border(
                bottom: pw.BorderSide(
                    width: 2.2,
                    color: PdfColors.black,
                    style: pw.BorderStyle.dotted))));

    // Fixed height = barcode height, so the rotated text gets a long enough
    // line and never wraps ("00 / 00 / 01") or spills over the bars.
    pw.Widget vertical(String s) => pw.SizedBox(
        width: 11 * k,
        height: 42 * k,
        child: pw.Center(
            child: pw.Transform.rotateBox(
                angle: 3.14159265 / 2,
                child: pw.Text(s,
                    maxLines: 1,
                    softWrap: false,
                    style: pw.TextStyle(
                        fontSize: 7.5 * k, fontWeight: pw.FontWeight.bold)))));

    pw.Widget kv(String a, String b) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1),
        child: pw.Row(children: [
          pw.Expanded(child: _t(a, size: 8.5 * k)),
          _t(b, size: 8.5 * k, bold: true, align: pw.TextAlign.right),
        ]));

    doc.addPage(pw.Page(
      pageFormat: cashierFormat(paper),
      build: (ctx) => pw.Column(
        mainAxisSize: pw.MainAxisSize.min,
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          if (logo != null)
            pw.Center(
                child: pw.SizedBox(
                    height: 62 * k, child: pw.Image(logo, fit: pw.BoxFit.contain)))
          else
            _t(_db.setting('shop_name'),
                size: 18 * k, bold: true, align: pw.TextAlign.center),
          pw.SizedBox(height: 6 * k),
          dots(),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              _t('${two(t.day)}.${two(t.month)}.${two(t.year % 100)}',
                  size: 12 * k, bold: true),
              _t('${two(t.day)}${DateFormat('MMMM').format(t)}',
                  size: 10 * k, color: PdfColors.grey600),
              _t(DateFormat('hh:mm a').format(t), size: 12 * k, bold: true),
            ],
          ),
          pw.SizedBox(height: 8 * k),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 3),
                  child: _t('TO CASHIER', size: 11 * k, bold: true)),
              _t(pad(seq, 3), size: 24 * k, bold: true),
            ],
          ),
          pw.SizedBox(height: 4 * k),
          pw.Container(
            padding: pw.EdgeInsets.fromLTRB(8 * k, 6 * k, 8 * k, 6 * k),
            decoration: pw.BoxDecoration(
                border: pw.Border.all(
                    width: 2.4,
                    color: PdfColors.black,
                    style: pw.BorderStyle.dashed)),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                // Currency word on the left; an equal empty box on the right
                // keeps the amount in the exact centre of the dashed box.
                pw.SizedBox(
                    width: 34 * k,
                    child: pw.Padding(
                        padding: const pw.EdgeInsets.only(bottom: 6),
                        child: _t(_db.setting('slip_currency_label'),
                            size: 12 * k, bold: true))),
                pw.Expanded(
                    child: _t(amount,
                        size: (amount.length > 6 ? 30 : 44) * k,
                        bold: true,
                        align: pw.TextAlign.center)),
                pw.SizedBox(width: 34 * k),
              ],
            ),
          ),
          pw.SizedBox(height: 8 * k),
          // Compact barcode like the original slip: about 60% of the paper
          // width, centred, short bars.
          pw.Center(
            child: pw.SizedBox(
              width: (cashierWidthMm(paper) -
                      2 * (narrow ? 2 : 3)) *
                  PdfPageFormat.mm *
                  0.6,
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  vertical(idDigits),
                  pw.SizedBox(width: 3 * k),
                  pw.Expanded(
                    child: pw.BarcodeWidget(
                        barcode: Barcode.code128(),
                        data: idDigits,
                        drawText: false,
                        height: 42 * k),
                  ),
                  pw.SizedBox(width: 3 * k),
                  vertical(pad(pay.id ?? 0, 4)),
                ],
              ),
            ),
          ),
          pw.Center(
              child: _t(under,
                  size: 9.5 * k, bold: true, align: pw.TextAlign.center)),
          pw.SizedBox(height: 6 * k),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              _t(j.jobNo, size: 11 * k, color: PdfColors.grey700),
              _t('${t.year}${pad(pay.id ?? 0, 4)}', size: 10 * k, bold: true),
            ],
          ),
          if (_db.flag('slip_details')) ...[
            pw.SizedBox(height: 6 * k),
            kv('Customer', d.customer.name),
            kv('Device', j.deviceTitle),
            kv('Total', _db.money(j.total)),
            kv('Paid (${pay.method})', _db.money(pay.amount)),
            kv('Balance', _db.money(remaining < 0 ? 0 : remaining)),
          ],
          // UPI QR for the exact amount printed on this slip.
          if (_showPayQr(pay.amount)) ...[
            pw.SizedBox(height: 8 * k),
            pw.Center(
                child: _payQrBlock(d, pay.amount,
                    size: (narrow ? 90 : 110), fs: 9 * k)),
          ],
          pw.SizedBox(height: 6 * k),
          pw.Container(
            color: PdfColors.black,
            padding: pw.EdgeInsets.symmetric(horizontal: 4 * k, vertical: 4 * k),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                _t(DateFormat('EEE, dd.MMMM yyyy').format(t),
                    size: 7.5 * k, bold: true, color: PdfColors.white),
                _t(_db.setting('slip_code'),
                    size: 7.5 * k, bold: true, color: PdfColors.white),
                _t('${DateFormat('HH:mm:ss').format(t)} ${DateFormat('a').format(t)}',
                    size: 7.5 * k, bold: true, color: PdfColors.white),
              ],
            ),
          ),
          pw.SizedBox(height: 4 * k),
          pw.Container(height: 0.8, color: PdfColors.black),
          pw.SizedBox(height: 8 * k),
        ],
      ),
    ));
    return doc.save();
  }

  static Future<Uint8List> cashier(JobDetail d, Payment pay) {
    if (_db.setting('cashier_style') != 'detailed') return cashierSlip(d, pay);
    return cashierDetailed(d, pay);
  }

  static Future<Uint8List> cashierDetailed(JobDetail d, Payment pay) async {
    await PdfFonts.ensure();
    final paper = _db.setting('cashier_paper');
    final narrow = cashierWidthMm(paper) <= 62;
    final fs = narrow ? 7.5 : 9.0;
    final l = _Lang.from(_db.setting('receipt_lang'));
    final j = d.job;
    final logo = await _logo();
    final doc = pw.Document(theme: PdfFonts.theme());

    final paidBefore = round2(d.payments
        .where((x) => (x.id ?? 0) < (pay.id ?? 0))
        .fold<double>(0, (s, x) => s + x.amount));
    final paidTo = round2(paidBefore + pay.amount);
    final remaining = round2(j.total - paidTo);

    pw.Widget kv(String k, String v, {bool bold = false, double? size}) =>
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 1.2),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                  flex: 5, child: _t(k, size: size ?? fs, bold: bold)),
              pw.Expanded(
                  flex: 6,
                  child: _t(v,
                      size: size ?? fs,
                      bold: bold,
                      align: pw.TextAlign.right)),
            ],
          ),
        );
    pw.Widget dash() => pw.Divider(
        height: 8,
        thickness: 0.6,
        color: PdfColors.black,
        borderStyle: pw.BorderStyle.dashed);

    final payQr = _showPayQr(pay.amount);
    final qrData =
        '${_db.setting('shop_name')}|${pay.billNo}|${j.jobNo}|${j.total.toStringAsFixed(2)}';

    doc.addPage(pw.Page(
      pageFormat: cashierFormat(paper),
      build: (ctx) => pw.Column(
        mainAxisSize: pw.MainAxisSize.min,
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          if (logo != null)
            pw.Center(
                child: pw.SizedBox(
                    width: narrow ? 26 : 34,
                    height: narrow ? 26 : 34,
                    child: pw.Image(logo))),
          pw.SizedBox(height: 2),
          _t(_db.setting('shop_name'),
              size: fs + 4, bold: true, align: pw.TextAlign.center),
          if (_db.setting('shop_name_ar').isNotEmpty)
            _t(_db.setting('shop_name_ar'),
                size: fs + 2, bold: true, align: pw.TextAlign.center),
          _t(_db.setting('shop_address'),
              size: fs - 0.5, align: pw.TextAlign.center),
          _t('Ph: ${_db.setting('shop_phone')}',
              size: fs - 0.5, align: pw.TextAlign.center),
          dash(),
          kv('Bill No', pay.billNo, bold: true),
          kv('Date', _dtFmt.format(pay.paidAt)),
          kv('Job ID', j.jobNo),
          kv('Customer', d.customer.name),
          kv('Phone', d.customer.phone),
          kv('Device', j.deviceTitle),
          if (j.imei.isNotEmpty && _db.flag('show_imei'))
            kv('IMEI', j.imei),
          dash(),
          kv('Repair Charge', _db.money(j.repairCharge)),
          kv('Parts Charge', _db.money(j.partsCharge)),
          if (j.discount > 0) kv('Discount', '-${_db.money(j.discount)}'),
          if (j.taxRate > 0)
            kv('Tax (${j.taxRate.toStringAsFixed(j.taxRate % 1 == 0 ? 0 : 1)}%)',
                _db.money(j.taxAmount)),
          dash(),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(vertical: 4),
            decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.black, width: 1.2)),
            child: pw.Column(children: [
              _t(l.ar && !l.en ? 'الإجمالي' : 'TOTAL',
                  size: fs, align: pw.TextAlign.center),
              _t(_db.money(j.total),
                  size: narrow ? 15 : 20,
                  bold: true,
                  align: pw.TextAlign.center),
            ]),
          ),
          pw.SizedBox(height: 4),
          if (paidBefore > 0) kv('Advance / Paid before', _db.money(paidBefore)),
          kv('Paid (${pay.method})', _db.money(pay.amount), bold: true),
          kv('Balance', _db.money(remaining < 0 ? 0 : remaining),
              bold: true, size: fs + 1),
          pw.SizedBox(height: 2),
          pw.Center(
            child: pw.Container(
              padding:
                  const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: pw.BoxDecoration(
                  border: pw.Border.all(width: 0.8),
                  borderRadius: pw.BorderRadius.circular(3)),
              child: _t(remaining <= 0 ? 'PAID IN FULL' : 'PART PAYMENT',
                  size: fs, bold: true),
            ),
          ),
          if (payQr) ...[
            pw.SizedBox(height: 6),
            pw.Center(
                child: _payQrBlock(d, pay.amount,
                    size: narrow ? 70 : 88, fs: fs)),
          ] else if (_db.flag('show_qr')) ...[
            pw.SizedBox(height: 6),
            pw.Center(child: _qr(qrData, narrow ? 70 : 88)),
            _t('Scan to verify', size: fs - 1, align: pw.TextAlign.center),
          ],
          dash(),
          _t(_db.setting('thanks_msg'),
              size: fs, bold: true, align: pw.TextAlign.center),
          if (l.ar)
            _t('شكراً لزيارتكم', size: fs, align: pw.TextAlign.center),
          pw.SizedBox(height: 6),
        ],
      ),
    ));
    return doc.save();
  }

  // ------------------------------------------------------- A4 final invoice
  static Future<Uint8List> invoice(JobDetail d, String invoiceNo) async {
    await PdfFonts.ensure();
    final l = _Lang.from(_db.setting('receipt_lang'));
    final j = d.job;
    final logo = await _logo();
    final doc = pw.Document(theme: PdfFonts.theme());
    final blue = PdfColor.fromInt(0xFF1565C0);

    pw.Widget cell(String s,
            {bool bold = false, pw.TextAlign align = pw.TextAlign.left}) =>
        pw.Padding(
            padding: const pw.EdgeInsets.all(6),
            child: _t(s, size: 10.5, bold: bold, align: align));

    pw.TableRow trow(String a, String b, {bool bold = false}) => pw.TableRow(
        children: [cell(a, bold: bold), cell(b, bold: bold, align: pw.TextAlign.right)]);

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(30),
      build: (ctx) => [
        _header(logo),
        pw.SizedBox(height: 10),
        pw.Divider(thickness: 1.2, color: blue),
        pw.SizedBox(height: 6),
        _titleBar('Final Invoice', 'الفاتورة النهائية', l),
        pw.SizedBox(height: 12),
        _row('Invoice No', 'رقم الفاتورة', invoiceNo, l,
            size: 12, boldValue: true),
        _row('Date', 'التاريخ', _dtFmt.format(DateTime.now()), l),
        _row('Job ID', 'رقم العمل', j.jobNo, l),
        _row('Receipt No', 'رقم الإيصال', j.receiptNo, l),
        _row('Customer', 'اسم العميل', d.customer.name, l),
        _row('Phone', 'الهاتف', d.customer.phone, l),
        _row('Device', 'الجهاز', j.deviceTitle, l),
        if (j.imei.isNotEmpty && _db.flag('show_imei'))
          _row('IMEI / Serial', 'الرقم التسلسلي', j.imei, l),
        _row('Problem', 'العطل', j.problem, l),
        _row('Received', 'تاريخ الاستلام', _dtFmt.format(j.receivedAt), l),
        _row(j.status == 'Returned' ? 'Returned (unrepaired)' : 'Delivered',
            j.status == 'Returned' ? 'تم الإرجاع بدون إصلاح' : 'تاريخ التسليم',
            j.deliveredAt == null ? '' : _dtFmt.format(j.deliveredAt!), l),
        pw.SizedBox(height: 16),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.6),
          columnWidths: {
            0: const pw.FlexColumnWidth(3),
            1: const pw.FlexColumnWidth(1.4)
          },
          children: [
            pw.TableRow(
              decoration: pw.BoxDecoration(color: PdfColor.fromInt(0xFFE8F0FE)),
              children: [
                cell('Description', bold: true),
                cell('Amount', bold: true, align: pw.TextAlign.right)
              ],
            ),
            trow('Repair / Labour Charge', _db.money(j.repairCharge)),
            trow('Parts Charge', _db.money(j.partsCharge)),
            trow('Subtotal', _db.money(j.subtotal)),
            if (j.discount > 0) trow('Discount', '-${_db.money(j.discount)}'),
            if (j.taxRate > 0)
              trow('Tax (${j.taxRate}%)', _db.money(j.taxAmount)),
            trow('TOTAL', _db.money(j.total), bold: true),
          ],
        ),
        pw.SizedBox(height: 14),
        _t('Payments', size: 11, bold: true),
        pw.SizedBox(height: 4),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.6),
          columnWidths: {
            0: const pw.FlexColumnWidth(2.2),
            1: const pw.FlexColumnWidth(2.2),
            2: const pw.FlexColumnWidth(1.2),
            3: const pw.FlexColumnWidth(1.4)
          },
          children: [
            pw.TableRow(
              decoration: pw.BoxDecoration(color: PdfColor.fromInt(0xFFE8F0FE)),
              children: [
                cell('Bill No', bold: true),
                cell('Date', bold: true),
                cell('Method', bold: true),
                cell('Amount', bold: true, align: pw.TextAlign.right),
              ],
            ),
            for (final p in d.payments)
              pw.TableRow(children: [
                cell(p.billNo),
                cell(_dFmt.format(p.paidAt)),
                cell(p.method),
                cell(_db.money(p.amount), align: pw.TextAlign.right),
              ]),
            if (d.payments.isEmpty)
              pw.TableRow(children: [
                cell('No payments'),
                cell(''),
                cell(''),
                cell('')
              ]),
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
          if (_showPayQr(d.balance > 0.009 ? d.balance : j.total))
            _payQrBlock(d, d.balance > 0.009 ? d.balance : j.total,
                size: 100, fs: 10)
          else
            pw.SizedBox(),
          pw.Container(
            width: 230,
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
                border: pw.Border.all(color: blue, width: 1.2)),
            child: pw.Column(children: [
              pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    _t('Total Paid', size: 11),
                    _t(_db.money(d.paid), size: 11, bold: true)
                  ]),
              pw.SizedBox(height: 4),
              pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    _t('Balance Due', size: 12, bold: true),
                    _t(_db.money(d.balance < 0 ? 0 : d.balance),
                        size: 14, bold: true)
                  ]),
            ]),
          ),
        ]),
        pw.SizedBox(height: 22),
        if (_db.flag('show_terms') && l.en)
          _t(_db.setting('terms_en'), size: 8.5, color: PdfColors.grey700),
        if (_db.flag('show_terms') && l.ar) ...[
          pw.SizedBox(height: 4),
          _t(_db.setting('terms_ar'),
              size: 8.5, color: PdfColors.grey700, align: pw.TextAlign.right),
        ],
        pw.SizedBox(height: 14),
        pw.Center(
            child: _t(_db.setting('thanks_msg'),
                size: 10, bold: true, align: pw.TextAlign.center)),
      ],
    ));
    return doc.save();
  }
}
