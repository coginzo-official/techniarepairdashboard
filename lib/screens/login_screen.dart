import 'package:flutter/material.dart';

import '../db/app_db.dart';
import '../widgets/common.dart';
import '../widgets/login_assets.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _u = TextEditingController(
      text: AppDb.instance.setting('last_user').isEmpty ? 'admin' : AppDb.instance.setting('last_user'));
  final _p = TextEditingController();
  bool _hide = true;
  bool _busy = false;
  String? _err;

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _err = null;
    });
    final ok = await AppDb.instance.login(_u.text, _p.text);
    if (!mounted) return;
    if (ok) {
      await AppDb.instance.saveSettings({'last_user': _u.text.trim()});
      AppNav.instance.login(_u.text.trim());
    } else {
      setState(() {
        _busy = false;
        _err = 'Invalid username or password';
      });
    }
  }

  Future<void> _forgot() async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _ForgotDialog(username: _u.text.trim()),
    );
    if (done == true && mounted) {
      _p.clear();
      setState(() => _err = null);
      toast(context, 'Password changed. You can log in now.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final db = AppDb.instance;
    return Scaffold(
      body: Row(children: [
        Expanded(
          flex: 5,
          child: Center(
            child: SizedBox(
              width: 380,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Image.memory(kLoginLogo, width: 96, height: 96, filterQuality: FilterQuality.high),
                const SizedBox(height: 8),
                const Text('TECHNIA',
                    style: TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: kBlue)),
                Text('Repair Shop Management', style: TextStyle(color: Colors.grey.shade700)),
                const SizedBox(height: 6),
                const Text('Smart Repair. Happy Customers.',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 28),
                TextField(
                  controller: _u,
                  decoration: const InputDecoration(
                      labelText: 'Username', prefixIcon: Icon(Icons.person_outline)),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _p,
                  obscureText: _hide,
                  onSubmitted: (_) => _login(),
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                        icon: Icon(_hide ? Icons.visibility : Icons.visibility_off),
                        onPressed: () => setState(() => _hide = !_hide)),
                  ),
                ),
                if (_err != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(_err!, style: TextStyle(color: Colors.red.shade700)),
                  ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                      onPressed: _busy ? null : _login, child: const Text('Login')),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _busy ? null : _forgot,
                    child: const Text('Forgot password?'),
                  ),
                ),
                const SizedBox(height: 4),
                Text('Default login: admin / admin123 (change in Settings)',
                    style: TextStyle(color: Colors.grey.shade500, fontSize: 12)),
              ]),
            ),
          ),
        ),
        Expanded(
          flex: 4,
          child: Stack(fit: StackFit.expand, children: [
            // Background photo
            Image.memory(
              kLoginBg,
              fit: BoxFit.cover,
              alignment: Alignment.center,
              filterQuality: FilterQuality.high,
              errorBuilder: (_, e, ___) {
                debugPrint('login background failed to load: $e');
                return Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                        colors: [kNavy, kBlue],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight),
                  ),
                );
              },
            ),
            // Blue tint overlay so the white text stays readable
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [kNavy.withAlpha(150), kNavy.withAlpha(215)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Image.memory(kLoginLogo, width: 120, height: 120, filterQuality: FilterQuality.high),
                  const SizedBox(height: 20),
                  Text(db.setting('shop_name'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 26, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  const Text('Works fully offline.\nYour data stays on this computer.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 15)),
                ]),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _ForgotDialog extends StatefulWidget {
  final String username;
  const _ForgotDialog({required this.username});
  @override
  State<_ForgotDialog> createState() => _ForgotDialogState();
}

class _ForgotDialogState extends State<_ForgotDialog> {
  late final _user = TextEditingController(text: widget.username.isEmpty ? 'admin' : widget.username);
  final _code = TextEditingController();
  final _new1 = TextEditingController();
  final _new2 = TextEditingController();
  bool _busy = false;
  String? _err;

  Future<void> _reset() async {
    if (_new1.text.length < 4) {
      setState(() => _err = 'New password must be at least 4 characters.');
      return;
    }
    if (_new1.text != _new2.text) {
      setState(() => _err = 'Passwords do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    await Future<void>.delayed(const Duration(milliseconds: 50)); // let the spinner paint
    final err = await AppDb.instance
        .resetPasswordWithRecovery(_user.text, _code.text, _new1.text);
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _err = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reset password'),
    content: SizedBox(
      width: 400,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Enter the recovery code (only the software owner has it) and choose a new password.',
            style: TextStyle(fontSize: 13)),
        const SizedBox(height: 12),
        Field('Username', _user),
        const SizedBox(height: 10),
        Field('Recovery code', _code),
        const SizedBox(height: 10),
        Field('New password', _new1, obscure: true),
        const SizedBox(height: 10),
        Field('Repeat new password', _new2, obscure: true),
        if (_err != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_err!, style: TextStyle(color: Colors.red.shade700)),
          ),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
      ]),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
      FilledButton(onPressed: _busy ? null : _reset, child: const Text('Reset password')),
    ],
  );
}