import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// The version of THIS build. Raise it every time you publish a new release
/// (it must match the "version" you write in the update manifest).
const String kAppVersion = '1.0.1';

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
    // A changing ?t= value stops GitHub's cache from serving an old copy.
    final fresh = uri.replace(queryParameters: {
      ...uri.queryParameters,
      't': DateTime.now().millisecondsSinceEpoch.toString(),
    });
    final res = await http.get(fresh, headers: {'Cache-Control': 'no-cache'})
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw 'Update server answered ${res.statusCode}.';
    }
    final m = jsonDecode(utf8.decode(res.bodyBytes));
    if (m is! Map) throw 'The update file is not valid.';

    List<String> argsOf(Map e) => e['args'] is List
        ? [for (final a in e['args']) a.toString()]
        : const ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'];

    // Every version listed in the file (history). The top-level
    // version/url/notes are the newest one and are kept for older apps.
    final entries = <Map>[
      if (m['versions'] is List)
        for (final e in m['versions'])
          if (e is Map && e['version'] != null && e['url'] != null) e,
      if (m['version'] != null && m['url'] != null) m,
    ];
    if (entries.isEmpty) {
      throw 'The update file is missing "version" or "url".';
    }
    // Newest version overall.
    entries.sort((a, b) =>
        compareVersions(b['version'].toString(), a['version'].toString()));
    final latest = entries.first;
    if (compareVersions(latest['version'].toString(), kAppVersion) <= 0) {
      return null; // already up to date
    }
    // Notes of every version newer than the installed one, newest first.
    final seen = <String>{};
    final notes = <String>[];
    for (final e in entries) {
      final v = e['version'].toString();
      if (compareVersions(v, kAppVersion) <= 0 || !seen.add(v)) continue;
      final n = (e['notes'] ?? '').toString().trim();
      notes.add(n.isEmpty ? v : '$v: $n');
    }
    return UpdateInfo(
      version: latest['version'].toString(),
      url: latest['url'].toString(),
      notes: notes.join('\n'),
      sha256: (latest['sha256'] ?? '').toString().toLowerCase(),
      args: argsOf(latest),
    );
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
  /// A small helper script waits for the installer to finish and then starts
  /// the app again, so the restart does not depend on the installer itself.
  static Future<void> install(File installer, UpdateInfo info) async {
    if (!Platform.isWindows) {
      throw 'Automatic install is only available on Windows.';
    }
    final appExe = Platform.resolvedExecutable; // the running TECHNIA exe
    final exeName = p.basename(appExe);
    // The script restarts the app itself, so drop the installer's own restart.
    final args = info.args
        .where((a) => a.toUpperCase() != '/RESTARTAPPLICATIONS')
        .map((a) => a.contains(' ') ? '"$a"' : a)
        .join(' ');
    final bat = File(p.join(installer.parent.path, 'run_update.bat'));
    await bat.writeAsString([
      '@echo off',
      'rem wait for the app to close',
      'ping 127.0.0.1 -n 3 >nul',
      'start "" /wait "${installer.path}" $args',
      'ping 127.0.0.1 -n 3 >nul',
      'rem start the app unless the installer already did',
      'tasklist /FI "IMAGENAME eq $exeName" 2>nul | find /I "$exeName" >nul',
      'if errorlevel 1 start "" "$appExe"',
      '',
    ].join('\r\n'));
    await Process.start('cmd.exe', ['/c', bat.path],
        mode: ProcessStartMode.detached, runInShell: false);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    exit(0);
  }
}