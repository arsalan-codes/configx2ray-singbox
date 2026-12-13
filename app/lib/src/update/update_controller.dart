import 'dart:async';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';

import '../i18n/app_strings.dart';
import 'android_installer.dart';
import 'manifest.dart';
import 'semver.dart';
import 'update_service.dart';
import 'windows_updater.dart';

enum UpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  ready,
  installing,
  error,
}

/// Owns the in-app update flow: feed check, verified download and the platform
/// specific installation step. Version checks are throttled; downloads are
/// explicit and cancellable.
class UpdateController extends ChangeNotifier {
  UpdateController({UpdateService? service, DateTime Function()? clock})
    : _service = service ?? UpdateService(),
      _clock = clock ?? DateTime.now;

  static const _kAutoCheck = 'update_auto_check';
  static const _kLastCheck = 'update_last_check';
  static const autoCheckInterval = Duration(hours: 6);

  final UpdateService _service;
  final DateTime Function() _clock;

  SharedPreferences? _prefs;
  UpdatePhase _phase = UpdatePhase.idle;
  UpdateManifest? _manifest;
  PlatformRelease? _release;
  String _version = AppStrings.appVersion;
  int _build = 0;
  bool _autoCheck = true;
  bool _dismissed = false;
  DateTime? _lastCheckedAt;
  String? _errorCode;
  String? _errorDetail;
  bool _installerOpened = false;
  CancelToken? _downloadToken;
  int _received = 0;
  int _total = 0;
  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
  File? _downloaded;

  UpdatePhase get phase => _phase;
  UpdateManifest? get manifest => _manifest;
  PlatformRelease? get release => _release;
  String get currentVersionLabel =>
      _build > 0 ? '$_version+$_build' : _version;
  SemVer get currentVersion =>
      SemVer.tryParse(currentVersionLabel) ??
      const SemVer(0, 0, 0);
  bool get autoCheck => _autoCheck;
  DateTime? get lastCheckedAt => _lastCheckedAt;
  String? get errorCode => _errorCode;
  String? get errorDetail => _errorDetail;
  bool get installerOpened => _installerOpened;
  bool get checking => _phase == UpdatePhase.checking;
  bool get downloading =>
      _phase == UpdatePhase.downloading || _phase == UpdatePhase.verifying;
  bool get installReady => _phase == UpdatePhase.ready;
  bool get dismissed => _dismissed;

  bool get updateAvailable =>
      _phase == UpdatePhase.available &&
      _release != null &&
      _manifest != null &&
      _manifest!.latest.isNewerThan(currentVersion);

  double get progress {
    if (_total <= 0) return 0;
    return (_received / _total).clamp(0.0, 1.0).toDouble();
  }

  int get receivedBytes => _received;
  int get totalBytes => _total > 0 ? _total : (_release?.size ?? 0);

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _autoCheck = _prefs!.getBool(_kAutoCheck) ?? true;
    final checked = _prefs!.getInt(_kLastCheck);
    if (checked != null) {
      _lastCheckedAt = DateTime.fromMillisecondsSinceEpoch(checked);
    }
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) _version = info.version;
      _build = int.tryParse(info.buildNumber) ?? 0;
    } catch (_) {
      // AppStrings.appVersion is the fallback when platform info is missing.
    }
    notifyListeners();
  }

  /// Checks the feed once at launch if the throttle window has elapsed.
  Future<void> autoCheckIfDue() async {
    if (!_autoCheck) return;
    final last = _lastCheckedAt;
    if (last != null && _clock().difference(last) < autoCheckInterval) return;
    await check(silent: true);
  }

  Future<void> check({bool silent = false}) async {
    if (_installing || _phase == UpdatePhase.checking || downloading || _phase == UpdatePhase.installing) {
      return;
    }
    final previous = _phase;
    _phase = UpdatePhase.checking;
    _errorCode = null;
    _errorDetail = null;
    notifyListeners();

    // A failed background check must not consume the throttle window; the next
    // launch or resume retries instead of waiting six hours.
    var persistCheck = !silent;
    try {
      final manifest = await _service.fetchManifest();
      final platformKey = Platform.isAndroid
          ? androidAssetKey(manifest)
          : Platform.isWindows
          ? 'windows'
          : null;
      _manifest = manifest;
      _release = platformKey == null ? null : manifest.forPlatform(platformKey);
      if (_downloaded != null && !await _downloaded!.exists()) _downloaded = null;

      if (_release == null) {
        if (manifest.latest.isNewerThan(currentVersion)) {
          // The feed promises a newer release but has no artifact for this
          // platform: surface it instead of silently claiming "up to date".
          _phase = UpdatePhase.error;
          _errorCode = 'missing_asset';
          _errorDetail = platformKey == null
              ? 'No build is published for this platform.'
              : 'No $platformKey build is published for ${manifest.latest}.';
        } else {
          _phase = UpdatePhase.idle;
          _errorCode = 'unsupported_platform';
        }
      } else if (manifest.latest.isNewerThan(currentVersion)) {
        _phase = UpdatePhase.available;
        _dismissed = false;
      } else {
        _phase = UpdatePhase.upToDate;
      }
      // A publishing gap is transient; retry it on the next check.
      persistCheck = _errorCode != 'missing_asset';
    } on UpdateException catch (error) {
      _applyCheckError(error, silent, previous);
    } catch (error) {
      _applyCheckError(
        UpdateException('unexpected', error.toString()),
        silent,
        previous,
      );
    } finally {
      if (persistCheck) {
        _lastCheckedAt = _clock();
        final prefs = _prefs;
        if (prefs != null) {
          await prefs.setInt(_kLastCheck, _lastCheckedAt!.millisecondsSinceEpoch);
          await prefs.setBool(_kAutoCheck, _autoCheck);
        }
      }
      notifyListeners();
    }
  }

  void _applyCheckError(
    UpdateException error,
    bool silent,
    UpdatePhase previous,
  ) {
    if (silent) {
      // A background check failure must not replace a usable state or nag.
      _phase =
          previous == UpdatePhase.available || previous == UpdatePhase.upToDate
          ? previous
          : UpdatePhase.idle;
      return;
    }
    _errorCode = error.code;
    _errorDetail = error.message;
    _phase = UpdatePhase.error;
  }

  bool _installing = false;
  Future<void> downloadAndInstall() async {
    if (_installing || _phase == UpdatePhase.checking) return;
    _installing = true;
    try {
      await _runInstall();
    } finally {
      _installing = false;
    }
  }

  Future<void> _runInstall() async {
    if (!updateAvailable && _phase != UpdatePhase.available) return;
    final release = _release;
    final manifest = _manifest;
    if (release == null || manifest == null) return;

    _errorCode = null;
    _errorDetail = null;
    _installerOpened = false;

    try {
      final file = await _obtainArchive(release, manifest);
      if (Platform.isAndroid) {
        await _installAndroid(file);
      } else if (Platform.isWindows) {
        await _installWindows(file, manifest.latest);
      } else {
        _phase = UpdatePhase.idle;
        _errorCode = 'unsupported_platform';
        notifyListeners();
      }
    } on UpdateException catch (error) {
      if (error.code == 'cancelled') {
        _phase = UpdatePhase.available;
      } else {
        _phase = UpdatePhase.available;
        _errorCode = error.code;
        _errorDetail = error.message;
      }
      notifyListeners();
    } catch (error) {
      _phase = UpdatePhase.available;
      _errorCode = 'unexpected';
      _errorDetail = error.toString();
      notifyListeners();
    }
  }

  /// Called when the app returns to the foreground: finish an install that was
  /// waiting for the system permission screen, then retry a check that the
  /// throttle skipped after a failure.
  Future<void> onAppResumed() async {
    final downloaded = _downloaded;
    if (_errorCode == 'install_permission' &&
        downloaded != null &&
        await downloaded.exists() &&
        await AndroidInstaller.canInstall()) {
      await downloadAndInstall();
      return;
    }
    await autoCheckIfDue();
  }

  Future<File> _obtainArchive(
    PlatformRelease release,
    UpdateManifest manifest,
  ) async {
    final cached = _downloaded;
    if (cached != null) {
      if (await _service.verifyFile(cached, release)) return cached;
      // A cached file that no longer matches the feed is never installed.
      _downloaded = null;
      try {
        if (await cached.exists()) await cached.delete();
      } catch (_) {
        // The download below overwrites the same path.
      }
    }

    final directory = Directory(
      p.join((await getTemporaryDirectory()).path, 'updates'),
    );
    final extension = Platform.isAndroid ? 'apk' : 'zip';
    final fileName = 'DoomVpn-${manifest.latest.base}.$extension';
    _downloadToken = CancelToken();
    _received = 0;
    _total = release.size;
    _phase = UpdatePhase.downloading;
    notifyListeners();

    final file = await _service.download(
      release: release,
      directory: directory,
      fileName: fileName,
      cancelToken: _downloadToken!,
      onProgress: (received, total) {
        _received = received;
        _total = total ?? release.size;
        final now = _clock();
        if (now.difference(_lastProgressNotify) > const Duration(milliseconds: 120) ||
            _received >= _total) {
          _lastProgressNotify = now;
          notifyListeners();
        }
      },
    );
    _phase = UpdatePhase.verifying;
    notifyListeners();
    _downloaded = file;
    return file;
  }

  Future<void> _installAndroid(File apk) async {
    if (!await AndroidInstaller.compatible(apk.path)) {
      throw const UpdateException('incompatible', 'Check the package, version and signing certificate.');
    }
    final allowed = await AndroidInstaller.canInstall();
    if (!allowed) {
      await AndroidInstaller.openInstallSettings();
      _phase = UpdatePhase.available;
      _errorCode = 'install_permission';
      _errorDetail =
          'Allow installing unknown apps for DOOM VPN, then try again.';
      notifyListeners();
      return;
    }
    final opened = await AndroidInstaller.install(apk.path);
    if (!opened) {
      _phase = UpdatePhase.available;
      _errorCode = 'installer';
      _errorDetail = 'The system installer could not be opened.';
      notifyListeners();
      return;
    }
    _phase = UpdatePhase.ready;
    _installerOpened = true;
    notifyListeners();
  }

  Future<void> _installWindows(File zip, SemVer version) async {
    final installDir = File(Platform.resolvedExecutable).parent;
    if (!await WindowsUpdater.canWrite(installDir)) {
      _phase = UpdatePhase.available;
      _errorCode = 'not_writable';
      _errorDetail =
          'The application folder is not writable. Move DOOM VPN to a user folder and retry.';
      notifyListeners();
      return;
    }

    final plan = await WindowsUpdater.prepare(
      zip: zip,
      version: version,
      installDir: installDir,
      appPid: pid,
    );
    _phase = UpdatePhase.installing;
    notifyListeners();
    await WindowsUpdater.launch(plan);
    // Give the detached script time to start before this process releases the
    // executable and its DLLs.
    await Future<void>.delayed(const Duration(milliseconds: 900));
    exit(0);
  }

  void cancelDownload() {
    _downloadToken?.cancel();
  }

  Future<void> setAutoCheck(bool value) async {
    _autoCheck = value;
    await _prefs?.setBool(_kAutoCheck, value);
    notifyListeners();
  }

  void dismissBanner() {
    _dismissed = true;
    notifyListeners();
  }

  void clearError() {
    _errorCode = null;
    _errorDetail = null;
    if (_phase == UpdatePhase.error) _phase = UpdatePhase.idle;
    notifyListeners();
  }
}
