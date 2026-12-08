import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// ---- FILL THIS IN ----
/// Realtime Database URL, shown at the top of Build -> Realtime Database,
/// e.g. https://my-shop-default-rtdb.firebaseio.com (no trailing slash).
const String kFirebaseDbUrl = 'https://techinarepair-default-rtdb.firebaseio.com';

/// Debug runs from Android Studio skip the check so you are never locked out
/// while developing. Release builds (the installer) always require a code.
const bool kRequireLicense = !kDebugMode;

const String _salt = 'technia-license-v1';

enum ActivateResult { ok, invalid, alreadyUsed, network, error }

/// One-time install code: each code in the Realtime Database (node "licenses") can be
/// redeemed by ONE computer. The computer id is stored with the code, so the
/// same PC can reinstall, but a copied installer on another PC is refused.
/// Internet is needed ONLY for the first activation. After that the app starts
/// from the local license file with no internet and no code (updates keep it).
class LicenseService {
  static String get _base => '$kFirebaseDbUrl/licenses';

  static String normalize(String s) =>
      s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// Codes are shown as XXXX-XXXX-XXXX-XXXX but stored without dashes.
  static String _docId(String code) => normalize(code);

  static String? _machine;
  static Future<String> machineId() async {
    if (_machine != null) return _machine!;
    var raw = '';
    try {
      if (Platform.isWindows) {
        final r = await Process.run('reg', [
          'query',
          r'HKLM\SOFTWARE\Microsoft\Cryptography',
          '/v',
          'MachineGuid'
        ]);
        final m = RegExp(r'MachineGuid\s+REG_SZ\s+(\S+)')
            .firstMatch(r.stdout.toString());
        raw = m?.group(1) ?? '';
      }
    } catch (_) {}
    if (raw.isEmpty) {
      raw = '${Platform.localHostname}|${Platform.environment['USERNAME'] ?? ''}';
    }
    _machine = sha256.convert(utf8.encode('$_salt|$raw')).toString();
    return _machine!;
  }

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'license.json'));
  }

  static String _sig(String code, String machine) =>
      sha256.convert(utf8.encode('$_salt|$code|$machine')).toString();

  /// True when this computer already holds a valid activation.
  static Future<bool> isActivated() async {
    try {
      final f = await _file();
      if (!await f.exists()) return false;
      final m = jsonDecode(await f.readAsString());
      final machine = await machineId();
      return m is Map &&
          m['machine'] == machine &&
          m['sig'] == _sig('${m['code']}', machine);
    } catch (_) {
      return false;
    }
  }

  static Future<void> _save(String code) async {
    final machine = await machineId();
    final f = await _file();
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode(
        {'code': code, 'machine': machine, 'sig': _sig(code, machine)}));
  }

  static Future<void> clear() async {
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Redeems [input] for this computer.
  static Future<ActivateResult> activate(String input) async {
    final id = _docId(input);
    if (id.length < 12) return ActivateResult.invalid;
    final machine = await machineId();
    try {
      final uri = Uri.parse('$_base/$id.json');
      final get = await http
          .get(uri, headers: {'X-Firebase-ETag': 'true'})
          .timeout(const Duration(seconds: 20));
      if (get.statusCode != 200) return ActivateResult.error; // e.g. rules not published
      final data = jsonDecode(utf8.decode(get.bodyBytes));
      if (data is! Map) return ActivateResult.invalid; // "null" = no such code
      if (data['revoked'] == true) return ActivateResult.invalid;

      if (data['used'] == true) {
        // Same computer reinstalling: allowed. Anyone else: refused.
        if (data['machineId'] == machine) {
          await _save(id);
          return ActivateResult.ok;
        }
        return ActivateResult.alreadyUsed;
      }

      // Claim it. The if-match ETag makes this atomic: if two PCs try the same
      // code at once, only one write succeeds (the other gets 412).
      final etag = get.headers['etag'];
      final res = await http
          .put(uri,
              headers: {
                'Content-Type': 'application/json',
                if (etag != null) 'if-match': etag,
              },
              body: jsonEncode({
                ...data,
                'used': true,
                'machineId': machine,
                'activatedAt': DateTime.now().toUtc().toIso8601String(),
              }))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        await _save(id);
        return ActivateResult.ok;
      }
      if (res.statusCode == 412 || res.statusCode == 401 || res.statusCode == 403) {
        return ActivateResult.alreadyUsed; // someone claimed it first
      }
      return ActivateResult.error;
    } on SocketException {
      return ActivateResult.network;
    } on http.ClientException {
      return ActivateResult.network;
    } catch (e) {
      if (e.toString().contains('TimeoutException')) return ActivateResult.network;
      return ActivateResult.error;
    }
  }
}
