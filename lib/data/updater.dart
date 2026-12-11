// Automatic updates from the GitHub releases of the project.
//
// release_windows.ps1 and release_android.ps1 attach the builds to a GitHub
// release named after the version (`v1.2.3`):
//   FinancialApp-v1.2.3-windows.zip   the Windows build, without the seed
//   FinancialApp-v1.2.3.apk           the arm64 Android APK
// The app asks for the latest release, downloads the file for its platform
// when the release is newer, and then installs it: on Windows a small
// PowerShell script copies the files over the app once it has exited and
// starts it again; on Android the system installer opens.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';

const updateRepository = 'CrazyDr1972/FinancialApp';

/// `v1.2.3` -> `[1, 2, 3]`; null when [tag] is not a version.
List<int>? parseVersion(String tag) {
  final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$').firstMatch(tag.trim());
  if (match == null) return null;
  return [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
}

/// Whether [candidate] is a later version than [current].
bool isNewerVersion(String candidate, String current) {
  final a = parseVersion(candidate);
  final b = parseVersion(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

enum UpdatePlatform { windows, android }

class UpdateAsset {
  const UpdateAsset({
    required this.version,
    required this.name,
    required this.url,
    required this.size,
    this.sha256,
  });

  /// The release tag, e.g. `v1.2.3`.
  final String version;
  final String name;
  final Uri url;
  final int size;

  /// Hex digest GitHub reports for the file, when it does.
  final String? sha256;
}

/// The file for [platform] in a GitHub "latest release" response, if that
/// release is newer than [currentVersion].
UpdateAsset? selectUpdate(
  Map<String, dynamic> release,
  UpdatePlatform platform,
  String currentVersion,
) {
  if (release['draft'] == true || release['prerelease'] == true) return null;
  final tag = release['tag_name'];
  if (tag is! String || !isNewerVersion(tag, currentVersion)) return null;
  final suffix = switch (platform) {
    UpdatePlatform.windows => '-windows.zip',
    UpdatePlatform.android => '.apk',
  };
  for (final asset in (release['assets'] as List? ?? const [])) {
    if (asset is! Map) continue;
    final name = asset['name'];
    final url = asset['browser_download_url'];
    final size = asset['size'];
    if (name is! String || url is! String || size is! int) continue;
    if (!name.startsWith('FinancialApp-$tag') || !name.endsWith(suffix)) {
      continue;
    }
    final digest = asset['digest'];
    return UpdateAsset(
      version: tag,
      name: name,
      url: Uri.parse(url),
      size: size,
      sha256: digest is String && digest.startsWith('sha256:')
          ? digest.substring(7).toLowerCase()
          : null,
    );
  }
  return null;
}

class AppUpdater {
  AppUpdater({
    required this.currentVersion,
    required this.platform,
    required this.downloadFolder,
  });

  final String currentVersion;
  final UpdatePlatform platform;

  /// Where downloads are kept until installed.
  final Directory downloadFolder;

  static const _userAgent = 'FinancialApp-updater';

  /// The newer release's file for this platform, or null.
  Future<UpdateAsset?> check() async {
    final client = HttpClient()..userAgent = _userAgent;
    try {
      final request = await client
          .getUrl(
            Uri.https(
              'api.github.com',
              '/repos/$updateRepository/releases/latest',
            ),
          )
          .timeout(const Duration(seconds: 20));
      request.headers.set('Accept', 'application/vnd.github+json');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final body = await response.transform(utf8.decoder).join();
      // 404: no release yet.
      if (response.statusCode != 200) return null;
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;
      return selectUpdate(json, platform, currentVersion);
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads [asset] (or reuses an earlier complete download) and checks
  /// its size and, when GitHub gives one, its SHA-256.
  Future<File> download(UpdateAsset asset) async {
    await downloadFolder.create(recursive: true);
    final file = File(
      '${downloadFolder.path}${Platform.pathSeparator}${asset.name}',
    );
    if (await file.exists() && await _verify(file, asset)) return file;
    // Older downloads are no longer needed.
    await for (final entity in downloadFolder.list()) {
      if (entity is File) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
    final partial = File('${file.path}.part');
    final client = HttpClient()..userAgent = _userAgent;
    try {
      final request = await client.getUrl(asset.url);
      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException('Download failed (${response.statusCode})');
      }
      final sink = partial.openWrite();
      try {
        await response.pipe(sink);
      } catch (_) {
        await sink.close();
        rethrow;
      }
    } finally {
      client.close(force: true);
    }
    if (!await _verify(partial, asset)) {
      await partial.delete();
      throw const FormatException('The downloaded file is damaged.');
    }
    return partial.rename(file.path);
  }

  Future<bool> _verify(File file, UpdateAsset asset) async {
    if (await file.length() != asset.size) return false;
    final expected = asset.sha256;
    if (expected == null) return true;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == expected;
  }
}

/// The folder of the running Windows app, or null when it should not update
/// itself: a development build (the build machine gets its releases from
/// release_windows.ps1) or a folder it cannot write to.
Directory? windowsInstallFolder() {
  final exe = File(Platform.resolvedExecutable);
  final folder = exe.parent;
  final path = folder.path.toLowerCase().replaceAll('/', r'\');
  if (path.contains(r'\build\windows\')) return null;
  try {
    final probe = File('${folder.path}\\.update-probe');
    probe.writeAsStringSync('');
    probe.deleteSync();
  } catch (_) {
    return null;
  }
  return folder;
}

/// Unpacks the Windows [zip] next to it and starts a hidden PowerShell
/// script that waits for this process to exit, copies the new files over
/// [installFolder] and starts the app again. The caller must exit the app
/// right after.
Future<void> launchWindowsInstaller(File zip, Directory installFolder) async {
  final staging = Directory('${zip.path}.files');
  if (await staging.exists()) await staging.delete(recursive: true);
  await staging.create(recursive: true);
  await extractFileToDisk(zip.path, staging.path);
  final exeName = File(Platform.resolvedExecutable).uri.pathSegments.last;
  if (!await File('${staging.path}\\$exeName').exists()) {
    throw const FormatException('The update has no program file.');
  }

  String quote(String value) => "'${value.replaceAll("'", "''")}'";
  final log = '${zip.parent.path}\\update.log';
  final script = File('${zip.parent.path}\\install_update.ps1');
  await script.writeAsString('''
\$ErrorActionPreference = 'Continue'
\$source = ${quote(staging.path)}
\$target = ${quote(installFolder.path)}
\$exe = Join-Path \$target ${quote(exeName)}
Wait-Process -Id $pid -Timeout 60 -ErrorAction SilentlyContinue
robocopy \$source \$target /E /R:10 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
\$copied = \$LASTEXITCODE
"\$(Get-Date -Format s) robocopy \$copied" | Add-Content -LiteralPath ${quote(log)}
if (\$copied -lt 8) {
  Remove-Item -LiteralPath \$source -Recurse -Force -ErrorAction SilentlyContinue
}
Start-Process -FilePath \$exe -WorkingDirectory \$target
''', encoding: utf8);
  // A PowerShell started in detached mode does not run, so a normal one
  // starts the script through Start-Process, independent of this process,
  // and returns at once.
  final scriptArgument = quote('"${script.path}"');
  final result = await Process.run('powershell.exe', [
    '-NoProfile',
    '-ExecutionPolicy',
    'Bypass',
    '-Command',
    'Start-Process -FilePath powershell.exe -WindowStyle Hidden '
        "-ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', "
        "'-File', $scriptArgument)",
  ]);
  if (result.exitCode != 0) {
    throw ProcessException(
      'powershell.exe',
      const [],
      '${result.stderr}'.trim(),
      result.exitCode,
    );
  }
}
