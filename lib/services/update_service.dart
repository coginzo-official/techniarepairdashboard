import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// The version of THIS build. Raise it every time you publish a new release
/// (it must match the "version" you write in the update manifest).
const String kAppVersion = '1.0.0';

/// Where the app looks for new versions. Built in, so users never type it.
const String kUpdateManifestUrl =
    'https://raw.githubusercontent.com/coginzo-official/techniarepairdashboard/main/update.json';

/// What the update manifest (a small JSON file you host) contains:
/// {
///   "version": "1.0.1",
///   "url": "https://example.com/Technia-Setup-1.0.1.exe",
///   "notes": "Smaller barcode on the cashier slip",
///   "sha256": "optional checksum of the installer",
///   "args": ["/SILENT", "/CLOSEAPPLICATIONS", "/RESTARTAPPLICATIONS"]
/// }
class UpdateInfo {
  final String version;
  final String url;
  final String notes;
  final String sha256;
  final List<String> args;
  const UpdateInfo(
      {required this.version,
        required this.url,
        this.notes = '',
        this.sha256 = '',
        this.args = const ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS']});
}

class UpdateService {
  /// >0 if [a] is newer than [b] (compares 1.2.10 vs 1.2.9 numerically).
  static int compareVersions(String a, String b) {
    List<int> parts(String v) => v
        .split(RegExp(r'[.+-]'))
        .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    final x = parts(a), y = parts(b);
    for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
      final xi = i < x.length ? x[i] : 0, yi = i < y.length ? y[i] : 0;
      if (xi != yi) return xi.compareTo(yi);
    }
    return 0;
  }

  /// Reads the manifest. Returns the info when it describes a NEWER version
  /// than this build, null when the app is up to date. Throws on network /
  /// format errors so the screen can show the reason.
  static Future<UpdateInfo?> check(String manifestUrl) async {
    final uri = Uri.tryParse(manifestUrl.trim());
    if (uri == null || !uri.hasScheme) {
      throw 'The update link is not valid.';
    }
    final res = await http.get(uri).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw 'Update server answered ${res.statusCode}.';
    }
    final m = jsonDecode(utf8.decode(res.bodyBytes));
    if (m is! Map || m['version'] == null || m['url'] == null) {
      throw 'The update file is missing "version" or "url".';
    }
    final info = UpdateInfo(
      version: m['version'].toString(),
      url: m['url'].toString(),
      notes: (m['notes'] ?? '').toString(),
      sha256: (m['sha256'] ?? '').toString().toLowerCase(),
      args: m['args'] is List
          ? [for (final a in m['args']) a.toString()]
          : const ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'],
    );
    return compareVersions(info.version, kAppVersion) > 0 ? info : null;
  }

  /// Downloads the installer to the temp folder, reporting 0..1 progress.
  static Future<File> download(UpdateInfo info,
      {void Function(double)? onProgress}) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(info.url));
      final res = await client.send(req).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw 'Download failed (${res.statusCode}).';
      }
      final name = p.basename(Uri.parse(info.url).path).isEmpty
          ? 'update.exe'
          : p.basename(Uri.parse(info.url).path);
      final dir = await Directory.systemTemp.createTemp('technia_update_');
      final file = File(p.join(dir.path, name));
      final sink = file.openWrite();
      final total = res.contentLength ?? 0;
      var got = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress?.call(got / total);
      }
      await sink.close();
      if (info.sha256.isNotEmpty) {
        final digest = sha256.convert(await file.readAsBytes()).toString();
        if (digest != info.sha256) {
          await file.delete();
          throw 'The downloaded file is damaged (checksum mismatch).';
        }
      }
      return file;
    } finally {
      client.close();
    }
  }

  /// Starts the installer and closes the app so it can replace the files.
  /// The installer reopens the app when it finishes.
  static Future<void> install(File installer, UpdateInfo info) async {
    if (!Platform.isWindows) {
      throw 'Automatic install is only available on Windows.';
    }
    await Process.start(installer.path, info.args,
        mode: ProcessStartMode.detached, runInShell: false);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    exit(0);
  }
}