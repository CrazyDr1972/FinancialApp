import 'dart:convert';
import 'dart:io';

import 'database.dart';

/// Daily copies of the local database, as a safety net beside sync (the
/// free Supabase plan keeps no downloadable backups).
///
/// Files are `financial_app-<device>-<yyyyMMdd-HHmmss>.sqlite` in [folder];
/// the newest [keep] of this device are kept. To restore, close the app and
/// copy one over `financial_app.sqlite` in the app's data folder.
class DatabaseBackup {
  DatabaseBackup(
    this._db, {
    required this.folder,
    required String device,
    this.keep = 14,
    DateTime Function()? clock,
  }) : device = device.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_'),
       _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final Directory folder;
  final String device;
  final int keep;
  final DateTime Function() _clock;

  /// `<Dropbox>\FinancialApp\backups` on Windows, or null without Dropbox.
  static Directory? dropboxFolder() {
    for (final variable in ['LOCALAPPDATA', 'APPDATA']) {
      final base = Platform.environment[variable];
      if (base == null) continue;
      final info = File('$base\\Dropbox\\info.json');
      if (!info.existsSync()) continue;
      try {
        final json =
            jsonDecode(info.readAsStringSync()) as Map<String, Object?>;
        final account = (json['personal'] ?? json['business']) as Map?;
        final path = account?['path'] as String?;
        if (path != null) return Directory('$path\\FinancialApp\\backups');
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// This computer's name, to tell the desktop's backups from the laptop's.
  static String deviceName() =>
      Platform.environment['COMPUTERNAME'] ?? Platform.localHostname;

  static final _name = RegExp(r'^financial_app-(.+)-(\d{8})-(\d{6})\.sqlite$');

  /// This device's backups, newest first.
  List<(File, DateTime)> backups() {
    if (!folder.existsSync()) return [];
    final result = <(File, DateTime)>[];
    for (final entity in folder.listSync()) {
      if (entity is! File) continue;
      final match = _name.firstMatch(entity.uri.pathSegments.last);
      if (match == null || match.group(1) != device) continue;
      final d = match.group(2)!;
      final t = match.group(3)!;
      result.add((
        entity,
        DateTime(
          int.parse(d.substring(0, 4)),
          int.parse(d.substring(4, 6)),
          int.parse(d.substring(6, 8)),
          int.parse(t.substring(0, 2)),
          int.parse(t.substring(2, 4)),
          int.parse(t.substring(4, 6)),
        ),
      ));
    }
    result.sort((a, b) => b.$2.compareTo(a.$2));
    return result;
  }

  /// Writes a backup unless this device made one within [interval].
  /// Returns the new file, or null when none was due.
  Future<File?> backupIfDue({
    Duration interval = const Duration(hours: 24),
  }) async {
    final now = _clock();
    final existing = backups();
    if (existing.isNotEmpty && now.difference(existing.first.$2) < interval) {
      return null;
    }
    await folder.create(recursive: true);
    String two(int value) => value.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final file = File(
      '${folder.path}${Platform.pathSeparator}'
      'financial_app-$device-$stamp.sqlite',
    );
    // Written under another name first, so Dropbox and readers never see a
    // half-written backup. VACUUM INTO makes a consistent copy while the
    // database is in use.
    final partial = File('${file.path}.partial');
    if (partial.existsSync()) partial.deleteSync();
    await _db.customStatement(
      "VACUUM INTO '${partial.path.replaceAll("'", "''")}'",
    );
    await partial.rename(file.path);
    for (final (old, _) in backups().skip(keep)) {
      try {
        old.deleteSync();
      } catch (_) {
        // In use (e.g. being synced); the next backup retries.
      }
    }
    return file;
  }
}
