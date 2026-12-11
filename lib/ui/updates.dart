part of '../main.dart';

/// Talks to MainActivity.kt, which opens the Android installer.
const _updateChannel = MethodChannel('financialapp/update');

/// Automatic updates from GitHub releases (see lib/data/updater.dart):
/// checked at start, every few hours and when the app returns to the
/// foreground; a new version is downloaded in the background and then
/// offered.
extension _AppUpdates on _FinanceHomePageState {
  Future<void> _startUpdateChecks() async {
    if (!widget.checkUpdates || kIsWeb) return;
    final platform = switch (defaultTargetPlatform) {
      TargetPlatform.windows => UpdatePlatform.windows,
      TargetPlatform.android => UpdatePlatform.android,
      _ => null,
    };
    if (platform == null) return;
    try {
      if (platform == UpdatePlatform.windows) {
        _updateInstallFolder = windowsInstallFolder();
        if (_updateInstallFolder == null) return;
      }
      final temp = await getTemporaryDirectory();
      _updater = AppUpdater(
        currentVersion: appVersion,
        platform: platform,
        downloadFolder: Directory(
          '${temp.path}${Platform.pathSeparator}financial_app_updates',
        ),
      );
    } catch (error) {
      debugPrint('Updates unavailable: $error');
      return;
    }
    _updateTimer = Timer.periodic(
      const Duration(hours: 6),
      (_) => _checkForUpdate(),
    );
    _checkForUpdate();
  }

  /// Back in the foreground: retry an install that waited for the
  /// permission, else check again if the last check was a while ago.
  void _resumeUpdates() {
    final waiting = _updateAwaitingPermission;
    if (waiting != null) {
      _updateAwaitingPermission = null;
      _installAndroidUpdate(waiting);
      return;
    }
    final last = _lastUpdateCheck;
    if (last != null &&
        DateTime.now().difference(last) > const Duration(hours: 1)) {
      _checkForUpdate();
    }
  }

  Future<void> _checkForUpdate() async {
    final updater = _updater;
    if (updater == null || _updateBusy) return;
    _updateBusy = true;
    _lastUpdateCheck = DateTime.now();
    try {
      final asset = await updater.check();
      if (asset == null || asset.version == _declinedUpdate) return;
      final file = await updater.download(asset);
      // Not in the middle of an edit: a restart would lose it.
      while (mounted && _isEditing) {
        await Future<void>.delayed(const Duration(seconds: 15));
      }
      if (!mounted) return;
      await _offerUpdate(asset, file);
    } catch (error) {
      debugPrint('Update failed: $error');
    } finally {
      _updateBusy = false;
    }
  }

  Future<void> _offerUpdate(UpdateAsset asset, File file) async {
    final windows = _updateIsWindows;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Νέα έκδοση ${asset.version}'),
        content: Text(
          windows
              ? 'Η νέα έκδοση κατέβηκε. Η εφαρμογή θα κλείσει, θα '
                    'ενημερωθεί και θα ανοίξει ξανά.'
              : 'Η νέα έκδοση κατέβηκε. Θα ανοίξει η εγκατάσταση του '
                    'Android: πατήστε «Ενημέρωση».',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Αργότερα'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(windows ? 'Επανεκκίνηση' : 'Εγκατάσταση'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (accepted != true) {
      // Asked again at the next start.
      _declinedUpdate = asset.version;
      return;
    }
    if (windows) {
      await _installWindowsUpdate(file);
    } else {
      await _installAndroidUpdate(file);
    }
  }

  bool get _updateIsWindows =>
      _updater?.platform == UpdatePlatform.windows;

  Future<void> _installWindowsUpdate(File zip) async {
    final folder = _updateInstallFolder;
    if (folder == null) return;
    try {
      await _pendingWrite;
      await _saveWindowGeometry();
      await launchWindowsInstaller(zip, folder);
    } catch (error) {
      _showMessage('Αποτυχία ενημέρωσης: $error');
      return;
    }
    // The installer waits for this process to end before copying.
    final repository = _repository;
    _repository = null;
    try {
      await repository?.close();
    } catch (_) {}
    exit(0);
  }

  Future<void> _installAndroidUpdate(File apk) async {
    try {
      await _pendingWrite;
      final started = await _updateChannel.invokeMethod<bool>('installApk', {
        'path': apk.path,
      });
      if (started == false) {
        // The settings page to allow installs from this app is open; the
        // install resumes when the user comes back.
        _updateAwaitingPermission = apk;
      }
    } catch (error) {
      _showMessage('Αποτυχία ενημέρωσης: $error');
    }
  }
}
