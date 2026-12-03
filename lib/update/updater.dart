import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const releasesRepo = 'adrianoftyriel/LogisticsManager';

class ReleaseInfo {
  const ReleaseInfo({
    required this.tag,
    required this.build,
    required this.assetName,
    required this.assetUrl,
    this.size,
    this.sha256,
    this.notes = '',
  });

  final String tag;
  final int build;
  final String assetName;
  final String assetUrl;
  final int? size;
  final String? sha256;
  final String notes;
}

/// Pure release-selection logic, separate from I/O so it can be tested.
class ReleaseSelector {
  /// The build number in a tag like `v0.1.1002` or `v0.1.1002-dev`; null if it
  /// is not one of ours.
  static int? buildOf(String tag) {
    final m = RegExp(r'^v?\d+\.\d+\.(\d+)(-dev)?$').firstMatch(tag.trim());
    return m == null ? null : int.parse(m.group(1)!);
  }

  static bool isDevTag(String tag) => tag.trim().endsWith('-dev');

  /// Can this build update itself? Only CI-stamped builds know which release
  /// they came from; local and pull-request builds (build 0) do not.
  static bool supports(String currentTag, String channel) {
    final n = buildOf(currentTag);
    return n != null && n > 0 && (channel == 'production' || channel == 'dev');
  }

  /// The newest release in [channel] that has a download for this platform.
  /// Build numbers are only comparable within a channel (each channel is its own
  /// CI counter), so dev builds follow dev releases and production follows production.
  static ReleaseInfo? latest(
    List<dynamic> releases, {
    required String channel,
    required String platform,
  }) {
    ReleaseInfo? best;
    for (final r in releases) {
      if (r is! Map) continue;
      if (r['draft'] == true) continue;
      final tag = '${r['tag_name']}';
      final build = buildOf(tag);
      if (build == null) continue;
      final dev = isDevTag(tag);
      if (dev != (channel == 'dev') || (r['prerelease'] == true) != dev) {
        continue;
      }
      final asset = pickAsset(r['assets'] as List? ?? const [], platform);
      if (asset == null) continue;
      if (best == null || build > best.build) {
        final digest = '${asset['digest'] ?? ''}';
        best = ReleaseInfo(
          tag: tag,
          build: build,
          assetName: '${asset['name']}',
          assetUrl: '${asset['browser_download_url']}',
          size: asset['size'] as int?,
          sha256: digest.startsWith('sha256:') ? digest.substring(7) : null,
          notes: '${r['body'] ?? ''}',
        );
      }
    }
    return best;
  }

  /// `platform` is `android` or `windows`. Prefers the versioned file over the
  /// permanent-name copy so what we download is exactly the tagged build.
  static Map? pickAsset(List assets, String platform) {
    final suffix = platform == 'android' ? '.apk' : '-windows-x64.zip';
    final matches = [
      for (final a in assets)
        if (a is Map && '${a['name']}'.endsWith(suffix)) a,
    ];
    if (matches.isEmpty) return null;
    matches.sort(
      (a, b) => '${b['name']}'.length.compareTo('${a['name']}'.length),
    );
    return matches.first;
  }
}

enum UpdateState {
  idle,
  checking,
  available,
  downloading,
  installing,
  upToDate,
  error,
}

/// Checks GitHub Releases for a newer build of the same channel, downloads it and
/// installs it: Android hands the APK to the system installer, Windows swaps the
/// files and restarts.
class UpdateService extends ChangeNotifier {
  UpdateService({
    required this.currentTag,
    required this.channel,
    http.Client? client,
    String? platform,
  }) : _http = client ?? http.Client(),
       platform = platform ?? (Platform.isAndroid ? 'android' : 'windows');

  final String currentTag;
  final String channel;
  final String platform;
  final http.Client _http;

  static const _installer = MethodChannel(
    'ca.wallacenet.logistics_manager/installer',
  );

  UpdateState state = UpdateState.idle;
  String message = '';
  ReleaseInfo? available;
  double? progress;

  bool get supported =>
      ReleaseSelector.supports(currentTag, channel) &&
      (Platform.isAndroid || Platform.isWindows);
  int get currentBuild => ReleaseSelector.buildOf(currentTag) ?? 0;

  void _set(UpdateState s, [String m = '']) {
    state = s;
    message = m;
    notifyListeners();
  }

  /// Returns true if an update is available.
  Future<bool> check() async {
    if (!supported) {
      _set(UpdateState.idle, 'Updates are only available in released builds.');
      return false;
    }
    if (state == UpdateState.downloading || state == UpdateState.installing) {
      return available != null;
    }
    _set(UpdateState.checking, 'Checking for updates…');
    try {
      final r = await _http
          .get(
            Uri.parse(
              'https://api.github.com/repos/$releasesRepo/releases?per_page=30',
            ),
            headers: {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw 'GitHub answered HTTP ${r.statusCode}';
      final latest = ReleaseSelector.latest(
        jsonDecode(utf8.decode(r.bodyBytes)) as List,
        channel: channel,
        platform: platform,
      );
      if (latest != null && latest.build > currentBuild) {
        available = latest;
        _set(UpdateState.available, 'Version ${latest.tag} is available.');
        return true;
      }
      available = null;
      _set(UpdateState.upToDate, 'You have the latest version ($currentTag).');
      return false;
    } catch (e) {
      _set(UpdateState.error, 'Could not check for updates: $e');
      return false;
    }
  }

  /// Downloads the available release and starts installing it.
  Future<void> install() async {
    final info = available;
    if (info == null ||
        state == UpdateState.downloading ||
        state == UpdateState.installing) {
      return;
    }

    if (platform == 'android') {
      final ok = await _installer.invokeMethod<bool>('canInstall') ?? false;
      if (!ok) {
        await _installer.invokeMethod('openInstallSettings');
        _set(
          UpdateState.available,
          'Allow Logistics Manager to install apps, come back, and tap Install again.',
        );
        return;
      }
    }

    try {
      progress = 0;
      _set(UpdateState.downloading, 'Downloading ${info.tag}…');
      final dir = Directory(
        p.join((await getTemporaryDirectory()).path, 'updates'),
      );
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, info.assetName));
      await _download(info, file);

      if (info.sha256 != null) {
        final actual = sha256.convert(await file.readAsBytes()).toString();
        if (actual != info.sha256) {
          throw 'The download is corrupt (checksum mismatch).';
        }
      }

      _set(UpdateState.installing, 'Installing…');
      progress = null;
      if (platform == 'android') {
        await _installer.invokeMethod('install', {'path': file.path});
        // The system installer takes over; if the user cancels we are still here.
        _set(
          UpdateState.available,
          'Tap Install in the system prompt to finish updating.',
        );
      } else {
        await _installWindows(file, dir);
      }
    } catch (e) {
      progress = null;
      _set(UpdateState.error, 'Update failed: $e');
    }
  }

  Future<void> _download(ReleaseInfo info, File dest) async {
    final req = http.Request('GET', Uri.parse(info.assetUrl));
    final res = await _http.send(req).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw 'download failed (HTTP ${res.statusCode})';
    final total = res.contentLength ?? info.size ?? 0;
    var got = 0;
    final sink = dest.openWrite();
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) {
          progress = got / total;
          notifyListeners();
        }
      }
    } finally {
      await sink.close();
    }
  }

  /// Unzips the release into a staging folder, then hands over to a small PowerShell
  /// script that waits for this process to exit, copies the files over the
  /// install folder and starts the new version.
  Future<void> _installWindows(File zip, Directory work) async {
    final stage = Directory(p.join(work.path, 'staged'));
    await extractFileToDisk(zip.path, stage.path);
    final exe = File(Platform.resolvedExecutable);
    final appDir = exe.parent.path;
    final exeName = p.basenameWithoutExtension(exe.path);

    final script = File(p.join(work.path, 'apply-update.ps1'));
    await script.writeAsString(
      windowsUpdateScript(
        stage: stage.path,
        appDir: appDir,
        exeName: exeName,
        log: p.join(work.path, 'update.log'),
      ),
    );
    await Process.start('powershell.exe', [
      '-NoProfile',
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      script.path,
    ], mode: ProcessStartMode.detached);
    exit(0);
  }

  @visibleForTesting
  static String windowsUpdateScript({
    required String stage,
    required String appDir,
    required String exeName,
    required String log,
  }) {
    String q(String s) => "'${s.replaceAll("'", "''")}'";
    return '''
\$ErrorActionPreference = 'Stop'
\$stage = ${q(stage)}
\$appDir = ${q(appDir)}
\$name = ${q(exeName)}
\$log = ${q(log)}
try {
  # Wait (up to 30 s) for the running app to exit so its files are unlocked.
  for (\$i = 0; \$i -lt 30; \$i++) {
    if (-not (Get-Process -Name \$name -ErrorAction SilentlyContinue)) { break }
    Start-Sleep -Seconds 1
  }
  Copy-Item -Path (Join-Path \$stage '*') -Destination \$appDir -Recurse -Force
} catch {
  \$_ | Out-String | Set-Content -Path \$log
} finally {
  Start-Process -FilePath (Join-Path \$appDir (\$name + '.exe'))
}
''';
  }
}
