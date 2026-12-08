import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// The version of THIS build. Raise it every time you publish a new release
/// (it must match the "version" you write in the update manifest).
const String kAppVersion = '1.0.2.1';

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

  /// Downloads the installer to the temp folder, reporting 0..1 progress
  /// (not called when the server does not send the size).
  static Future<File> download(UpdateInfo info,
      {void Function(double)? onProgress}) async {
    final uri = Uri.tryParse(info.url.trim());
    if (uri == null || !uri.hasScheme || !uri.host.isNotEmpty) {
      throw 'The download link in the update file is not valid.';
    }
    final client = http.Client();
    Directory? dir;
    IOSink? sink;
    try {
      final res = await client
          .send(http.Request('GET', uri)) // follows redirects (GitHub releases)
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw 'Download failed (${res.statusCode}).';
      }
      var name = p.basename(uri.path);
      if (name.isEmpty || !name.toLowerCase().endsWith('.exe')) {
        name = 'update.exe';
      }
      dir = await Directory.systemTemp.createTemp('technia_update_');
      final file = File(p.join(dir.path, name));
      sink = file.openWrite();
      final total = res.contentLength ?? 0;
      var got = 0;
      // A stalled connection fails after 60s without data instead of hanging.
      await for (final chunk
      in res.stream.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) onProgress?.call((got / total).clamp(0.0, 1.0));
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (info.sha256.isNotEmpty) {
        final digest = sha256.convert(await file.readAsBytes()).toString();
        if (digest != info.sha256.trim().toLowerCase()) {
          throw 'The downloaded file is damaged (checksum mismatch).';
        }
      }
      return file;
    } catch (_) {
      // Release the file handle and remove the partial download.
      try {
        await sink?.close();
      } catch (_) {}
      try {
        await dir?.delete(recursive: true);
      } catch (_) {}
      rethrow;
    } finally {
      client.close();
    }
  }

  /// Starts the installer and closes the app so it can replace the files.
  ///
  /// A helper PowerShell SCRIPT FILE (the same proven way print_service and
  /// whatsapp_service start theirs; a long -EncodedCommand is fragile and is
  /// often blocked by antivirus) does the work after this app has exited:
  ///   1. waits for this app to close,
  ///   2. runs the installer silently and WAITS for it,
  ///   3. finds the installed exe (old path first, then the registry and
  ///      Program Files, because the installer may use another folder),
  ///   4. starts it again and retries until it is really running.
  /// Everything is logged to technia_update.log in the temp folder.
  /// Start-Process goes through ShellExecute, so the installer's administrator
  /// prompt (UAC) works; Process.start() alone would fail with error 740.
  static Future<void> install(File installer, UpdateInfo info) async {
    if (!Platform.isWindows) {
      throw 'Automatic install is only available on Windows.';
    }
    final args = [
      ...info.args.where((a) => a.toUpperCase() != '/RESTARTAPPLICATIONS'),
      '/NORESTART',
      if (!info.args.any((a) => a.toUpperCase() == '/SP-')) '/SP-',
      if (!info.args.any((a) => a.toUpperCase() == '/SUPPRESSMSGBOXES'))
        '/SUPPRESSMSGBOXES',
    ];
    String q(String v) => "'${v.replaceAll("'", "''")}'";
    final log = p.join(Directory.systemTemp.path, 'technia_update.log');
    final appExe = Platform.resolvedExecutable;
    final exeFile = p.basename(appExe);
    final appName = p.basenameWithoutExtension(appExe);
    final scriptFile =
    File(p.join(installer.parent.path, 'technia_update.ps1'));
    final script = r'''
$ErrorActionPreference = "Continue"
function Log($m) { try { Add-Content -Path $log -Value ("[" + (Get-Date) + "] " + $m) } catch {} }
Log "helper started, waiting for app pid $appPid to close"
try { Wait-Process -Id $appPid -Timeout 20 -ErrorAction SilentlyContinue } catch {}
Log "starting installer"
try {
  $pr = Start-Process -FilePath $installer -ArgumentList $installArgs -Wait -PassThru
  Log ("installer exit code " + $pr.ExitCode)
} catch { Log ("INSTALLER ERROR: " + $_) }
Start-Sleep -Seconds 3

function Find-Exe {
  if (Test-Path -LiteralPath $oldExe) { return $oldExe }
  $keys = @(
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')
  foreach ($k in $keys) {
    try {
      foreach ($e in (Get-ItemProperty -Path $k -ErrorAction SilentlyContinue)) {
        if (($e.DisplayName -like "*$appName*" -or $e.DisplayName -like '*TECHNIA*') -and $e.InstallLocation) {
          $c = Join-Path $e.InstallLocation $exeFile
          if (Test-Path -LiteralPath $c) { return $c }
        }
      }
    } catch {}
  }
  foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
    if (-not $root) { continue }
    try {
      $hit = Get-ChildItem -Path $root -Filter $exeFile -Recurse -Depth 3 -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($hit) { return $hit.FullName }
    } catch {}
  }
  return $null
}

for ($i = 1; $i -le 5; $i++) {
  if (Get-Process -Name $appName -ErrorAction SilentlyContinue) { Log "app is running"; break }
  $exe = Find-Exe
  if (-not $exe) { Log "could not find $exeFile"; Start-Sleep -Seconds 3; continue }
  Log ("attempt $i, starting " + $exe)
  try { Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe) }
  catch { Log ("START ERROR: " + $_) }
  Start-Sleep -Seconds 5
}
Log "helper finished"
''';
    final header = [
      '\$log = ${q(log)}',
      '\$installer = ${q(installer.path)}',
      '\$oldExe = ${q(appExe)}',
      '\$exeFile = ${q(exeFile)}',
      '\$appName = ${q(appName)}',
      '\$appPid = $pid',
      '\$installArgs = @(${args.map(q).join(',')})',
    ].join('\n');
    // BOM so Windows PowerShell reads non-ASCII user names in paths correctly.
    await scriptFile.writeAsBytes(
        [0xEF, 0xBB, 0xBF, ...utf8.encode('$header\n$script')],
        flush: true);
    try {
      File(log).deleteSync();
    } catch (_) {}
    // Normal start mode, exactly like print_service / whatsapp_service (those
    // helpers are known to start on these PCs). Detached mode launches
    // powershell.exe without a console and it can fail to start at all, which
    // left the app closing with nothing to bring it back.
    var helperStarted = false;
    try {
      final proc = await Process.start('powershell', [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptFile.path,
      ]);
      // Drain output so the pipes never block; the helper prints nothing.
      proc.stdout.drain<void>().catchError((_) {});
      proc.stderr.drain<void>().catchError((_) {});
      // Do not close the app until the helper proves it is running (it writes
      // the first line of the log), so a failed start is never silent.
      for (var i = 0; i < 40 && !helperStarted; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        helperStarted = File(log).existsSync();
      }
    } catch (_) {}
    if (!helperStarted) {
      // Fallback: run the installer on its own through cmd "start" (handles
      // the administrator prompt). The installer may relaunch the app itself.
      try {
        await Process.start(
            'cmd.exe', ['/c', 'start', '""', installer.path, ...args],
            mode: ProcessStartMode.detached, runInShell: false);
      } catch (e) {
        throw 'Could not start the installer: $e';
      }
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    exit(0);
  }
}
