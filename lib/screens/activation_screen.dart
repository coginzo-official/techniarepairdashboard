import 'package:flutter/material.dart';

import '../services/license_service.dart';
import '../widgets/common.dart';

/// Shows [child] only on a computer that holds a valid install code.
class LicenseGate extends StatefulWidget {
  final Widget child;
  const LicenseGate({super.key, required this.child});
  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  bool? _ok;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ok = !kRequireLicense || await LicenseService.isActivated();
    if (!mounted) return;
    setState(() => _ok = ok);
  }

  @override
  Widget build(BuildContext context) {
    if (_ok == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_ok == true) return widget.child;
    return _ActivationScreen(onDone: () => setState(() => _ok = true));
  }
}

class _ActivationScreen extends StatefulWidget {
  final VoidCallback onDone;
  const _ActivationScreen({required this.onDone});
  @override
  State<_ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<_ActivationScreen> {
  final _c = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await LicenseService.activate(_c.text);
    if (!mounted) return;
    switch (r) {
      case ActivateResult.ok:
        widget.onDone();
        return;
      case ActivateResult.invalid:
        _error = 'This install code is not valid.';
        break;
      case ActivateResult.alreadyUsed:
        _error = 'This code was already used on another computer.';
        break;
      case ActivateResult.network:
        _error = 'No internet connection. Connect once to activate.';
        break;
      case ActivateResult.error:
        _error = 'Could not activate. Please try again.';
        break;
    }
    setState(() => _busy = false);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.vpn_key_outlined, size: 48, color: kBlue),
              const SizedBox(height: 12),
              const Text('Activate TECHNIA',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              const Text(
                  'Enter the one-time install code you received. '
                  'It works on one computer only.',
                  textAlign: TextAlign.center),
              const SizedBox(height: 18),
              TextField(
                controller: _c,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                    labelText: 'Install code', hintText: 'XXXX-XXXX-XXXX-XXXX'),
                onSubmitted: (_) => _busy ? null : _go(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: TextStyle(color: Colors.red.shade700)),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                    onPressed: _busy ? null : _go,
                    child: Text(_busy ? 'Checking...' : 'Activate')),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
