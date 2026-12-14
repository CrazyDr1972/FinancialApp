import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase/supabase.dart';

import 'database.dart';
import 'sync.dart';

/// [SyncRemote] on the tables of `supabase/schema.sql`. Row level security
/// limits every query to the signed-in user's rows.
class SupabaseRemote implements SyncRemote {
  SupabaseRemote(this._client);

  final SupabaseClient _client;

  /// Private bucket; each user's images sit in a folder named by user id.
  static const bucket = 'images';

  String get _userId {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) throw const AuthException('Δεν έχετε συνδεθεί.');
    return userId;
  }

  String _path(String transactionId) => '$_userId/$transactionId';

  @override
  Future<void> push(String table, String key, List<SyncRow> rows) async {
    final userId = _userId;
    await _ofTable(
      table,
      () => _client.from(table).upsert([
        for (final row in rows) {...row, 'user_id': userId},
      ], onConflict: 'user_id,$key'),
    );
  }

  @override
  Future<List<SyncRow>> pull(String table, int cursor, int limit) => _ofTable(
    table,
    () => _client
        .from(table)
        .select()
        .gt('seq', cursor)
        .order('seq', ascending: true)
        .limit(limit),
  );

  Future<T> _ofTable<T>(String table, Future<T> Function() request) async {
    try {
      return await request();
    } on PostgrestException catch (e) {
      // PostgREST's and Postgres' codes for a table or a column that does
      // not exist. Only optional tables are then skipped.
      if (const {'PGRST205', '42P01', 'PGRST204', '42703'}.contains(e.code)) {
        throw MissingTableException(table);
      }
      rethrow;
    }
  }

  @override
  Future<void> uploadImage(String transactionId, Uint8List bytes) => _client
      .storage
      .from(bucket)
      .uploadBinary(
        _path(transactionId),
        bytes,
        fileOptions: const FileOptions(
          upsert: true,
          contentType: 'application/octet-stream',
        ),
      );

  @override
  Future<Uint8List?> downloadImage(String transactionId) async {
    try {
      return await _client.storage.from(bucket).download(_path(transactionId));
    } on StorageException catch (e) {
      final notFound =
          e.statusCode == '404' ||
          e.error == 'not_found' ||
          e.message.toLowerCase().contains('not found');
      if (notFound) return null;
      rethrow;
    }
  }

  @override
  Future<void> deleteImage(String transactionId) =>
      _client.storage.from(bucket).remove([_path(transactionId)]);
}

enum SyncState { off, idle, syncing, error }

/// Sign-in to Supabase and the sync status shown in the app.
///
/// The project URL and key and the session (not the password) are kept in
/// [SharedPreferences], so the device stays signed in across restarts.
class SyncService extends ChangeNotifier {
  SyncService(this._db);

  final AppDatabase _db;

  static const _urlKey = 'sync-url';
  static const _apiKeyKey = 'sync-key';
  static const _sessionKey = 'sync-session';

  SupabaseClient? _client;
  StreamSubscription<AuthState>? _authChanges;
  Future<SyncResult?>? _running;

  SyncState state = SyncState.off;
  String? error;
  DateTime? lastSync;

  /// The server still lacks one of the budget's tables.
  bool budgetTableMissing = false;

  /// The same for the investments'.
  bool investmentTablesMissing = false;

  String? get email => _client?.auth.currentUser?.email;
  bool get enabled => _client != null;

  /// Saved project URL and key, to prefill the sign-in form.
  Future<({String url, String key})> savedProject() async {
    final preferences = await SharedPreferences.getInstance();
    return (
      url: preferences.getString(_urlKey) ?? '',
      key: preferences.getString(_apiKeyKey) ?? '',
    );
  }

  /// Opens the saved sign-in, if any. Works offline: the session is
  /// refreshed on the first sync that reaches the server.
  Future<void> restore() async {
    final preferences = await SharedPreferences.getInstance();
    final url = preferences.getString(_urlKey);
    final key = preferences.getString(_apiKeyKey);
    final session = preferences.getString(_sessionKey);
    if (url == null || key == null || session == null) return;
    _open(url, key);
    state = SyncState.idle;
    await _recover(session);
    notifyListeners();
  }

  Future<bool> _recover(String session) async {
    try {
      await _client!.auth.recoverSession(session);
      return true;
    } catch (e) {
      state = SyncState.error;
      error = describeError(e);
      return false;
    }
  }

  Future<void> signIn({
    required String url,
    required String key,
    required String email,
    required String password,
  }) async {
    await _close();
    _open(url, key);
    try {
      await _client!.auth.signInWithPassword(email: email, password: password);
    } catch (_) {
      await _close();
      rethrow;
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_urlKey, url);
    await preferences.setString(_apiKeyKey, key);
    state = SyncState.idle;
    error = null;
    notifyListeners();
  }

  Future<void> signOut() async {
    try {
      await _client?.auth.signOut();
    } catch (_) {
      // Offline: forgetting the session locally is enough.
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_sessionKey);
    await _close();
    state = SyncState.off;
    error = null;
    notifyListeners();
  }

  /// Whether the server already holds data (from another device).
  Future<bool> serverHasData() async {
    final client = _client;
    if (client == null) return false;
    final rows = await client.from('transactions').select('id').limit(1);
    return rows.isNotEmpty;
  }

  /// Sends local changes and fetches the others'. Calls made while a sync
  /// runs share its result. Returns null when signed out or on failure
  /// ([error] says why).
  Future<SyncResult?> sync() {
    if (_client == null) return Future.value();
    return _running ??= _sync().whenComplete(() => _running = null);
  }

  Future<SyncResult?> _sync() async {
    final client = _client!;
    state = SyncState.syncing;
    notifyListeners();
    try {
      if (client.auth.currentSession == null) {
        final preferences = await SharedPreferences.getInstance();
        final session = preferences.getString(_sessionKey);
        if (session == null || !await _recover(session)) {
          throw StateError(error ?? 'Συνδεθείτε ξανά.');
        }
      }
      final engine = SyncEngine(_db, SupabaseRemote(client));
      final result = await engine.sync();
      budgetTableMissing = engine.missingTables.any(
        (table) => !table.startsWith('investment_'),
      );
      investmentTablesMissing = engine.missingTables.any(
        (table) => table.startsWith('investment_'),
      );
      state = SyncState.idle;
      error = null;
      lastSync = DateTime.now();
      return result;
    } catch (e) {
      state = SyncState.error;
      error = describeError(e);
      return null;
    } finally {
      notifyListeners();
    }
  }

  void _open(String url, String key) {
    final client = _client = SupabaseClient(url, key);
    _authChanges = client.auth.onAuthStateChange.listen((change) async {
      // Keep every new or refreshed session. A failed refresh while
      // offline must not forget the device's sign-in, so the stored
      // session is only removed by [signOut].
      final session = change.session;
      if (session == null) return;
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_sessionKey, jsonEncode(session.toJson()));
    }, onError: (_) {});
  }

  Future<void> _close() async {
    await _authChanges?.cancel();
    _authChanges = null;
    final client = _client;
    _client = null;
    await client?.dispose();
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  static String describeError(Object e) => switch (e) {
    AuthException(:final message) => 'Σύνδεση: $message',
    PostgrestException(:final message) => 'Διακομιστής: $message',
    StorageException(:final message) => 'Εικόνες: $message',
    StateError(:final message) => message,
    _
        when '$e'.contains('SocketException') ||
            '$e'.contains('ClientException') =>
      'Χωρίς σύνδεση στο διαδίκτυο.',
    _ => '$e',
  };
}
