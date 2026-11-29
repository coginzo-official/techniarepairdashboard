import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';

const kBlue = Color(0xFF1565C0);
const kNavy = Color(0xFF0F1F3D);
const kBg = Color(0xFFF4F6FA);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: kBlue, brightness: Brightness.light);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: kBg,
    fontFamily: 'NotoSans',
    fontFamilyFallback: const ['NotoSansArabic', 'Segoe UI'],
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Colors.grey.shade300)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Colors.grey.shade300)),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.grey.shade200)),
    ),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)))),
  );
}

/// Simple app-wide navigation + session state.
class AppNav extends ChangeNotifier {
  AppNav._();
  static final AppNav instance = AppNav._();

  bool loggedIn = false;
  String user = 'admin';
  int index = 0;
  int? focusJobId; // job to open when jumping to Payments / Status
  int refresh = 0;
  int? pendingReadyEmailJobId; // 'ready' email waits for this job's bill to be entered
  int? pendingReadyWaJobId; // 'ready' WhatsApp waits for this job's bill to be entered
  String? receiptQuery; // pre-fills the Receipts search when jumping there

  void login(String u) {
    loggedIn = true;
    user = u;
    index = 0;
    notifyListeners();
  }

  void logout() {
    loggedIn = false;
    pendingReadyEmailJobId = null;
    pendingReadyWaJobId = null;
    notifyListeners();
  }

  void go(int i, {int? jobId, String? query}) {
    index = i;
    focusJobId = jobId;
    receiptQuery = query;
    refresh++;
    notifyListeners();
  }
}

// Screen indexes
const kScrDashboard = 0;
const kScrNewRepair = 1;
const kScrCustomers = 2;
const kScrStatus = 3;
const kScrPayments = 4;
const kScrReceipts = 5;
const kScrSettings = 6;

final dateTimeFmt = DateFormat('dd-MM-yyyy hh:mm a');
final dateFmt = DateFormat('dd-MM-yyyy');

void toast(BuildContext c, String msg, {bool error = false}) {
  ScaffoldMessenger.of(c)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: error ? Colors.red.shade700 : null,
        behavior: SnackBarBehavior.floating,
        width: 520));
}

Future<bool> confirm(BuildContext c, String title, String body) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Yes')),
      ],
    ),
  );
  return r ?? false;
}

class PageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  const PageHeader(this.title, {super.key, this.subtitle, this.actions = const []});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              if (subtitle != null)
                Text(subtitle!, style: TextStyle(color: Colors.grey.shade600)),
            ]),
          ),
          ...actions,
        ]),
      );
}

class Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final String? title;
  final Widget? trailing;
  const Panel(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(16),
      this.title,
      this.trailing});
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: padding,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(children: [
                  Expanded(
                      child: Text(title!,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                  if (trailing != null) trailing!,
                ]),
              ),
            child,
          ]),
        ),
      );
}

class StatusChip extends StatelessWidget {
  final String status;
  const StatusChip(this.status, {super.key});

  static Color colorOf(String s) => StatusConfig.instance.colorOf(s);

  @override
  Widget build(BuildContext context) {
    final c = colorOf(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
          color: c.withOpacity(0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(status,
          style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

/// Emails must be `name@gmail.com`: letters, digits and dots before the @,
/// nothing else (no commas, spaces or other symbols).
final RegExp _gmailRe = RegExp(r'^[a-z0-9]+(\.[a-z0-9]+)*@gmail\.com$');

/// Lower-cases and trims an email address.
String cleanEmail(String s) => s.trim().toLowerCase();

bool isValidGmail(String s) => _gmailRe.hasMatch(cleanEmail(s));

/// Validator for email fields. Empty is allowed unless [required].
String? gmailValidator(String? v, {bool required = false}) {
  final s = (v ?? '').trim();
  if (s.isEmpty) return required ? 'Required' : null;
  if (!isValidGmail(s)) {
    return 'Use a Gmail address like name@gmail.com (no commas or symbols)';
  }
  return null;
}

class Field extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final int maxLines;
  final bool number;
  final bool phone;
  final bool email;
  final bool required;
  final bool obscure;
  final String? hint;
  final void Function(String)? onChanged;
  final void Function(String)? onSubmit;
  final Widget? suffix;
  final bool readOnly;
  final FocusNode? focusNode;
  final TextInputAction? textInputAction;
  const Field(this.label, this.controller,
      {super.key,
      this.maxLines = 1,
      this.number = false,
      this.phone = false,
      this.email = false,
      this.required = false,
      this.obscure = false,
      this.hint,
      this.onChanged,
      this.onSubmit,
      this.suffix,
      this.readOnly = false,
      this.focusNode,
      this.textInputAction});

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: controller,
        focusNode: focusNode,
        textInputAction: textInputAction,
        maxLines: maxLines,
        obscureText: obscure,
        readOnly: readOnly,
        onChanged: onChanged,
        onFieldSubmitted: onSubmit,
        keyboardType: number
            ? const TextInputType.numberWithOptions(decimal: true)
            : phone
                ? TextInputType.phone
                : email
                    ? TextInputType.emailAddress
                    : null,
        inputFormatters: number
            ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))]
            : email
                ? [
                    // only letters, digits, dot and @ - blocks commas, spaces, symbols
                    FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9.@]')),
                    TextInputFormatter.withFunction((o, n) =>
                        n.copyWith(text: n.text.toLowerCase())),
                  ]
                : null,
        decoration: InputDecoration(
            labelText: required ? '$label *' : label, hintText: hint, suffixIcon: suffix),
        validator: email
            ? (v) => gmailValidator(v, required: required)
            : required
                ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null
                : null,
      );
}

double parseNum(String s) => double.tryParse(s.trim()) ?? 0;

class Stat extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final String? sub;
  const Stat(this.label, this.value, this.icon, this.color, {super.key, this.sub});
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                Text(value,
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                if (sub != null)
                  Text(sub!, style: TextStyle(color: Colors.grey.shade500, fontSize: 11)),
              ]),
            ),
          ]),
        ),
      );
}
