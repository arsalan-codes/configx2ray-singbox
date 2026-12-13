import 'package:flutter/services.dart';

/// Bridges to the Android activity that launches the package installer for a
/// downloaded APK. The OS still shows its own confirmation dialog; this is a
/// platform requirement, not a missing feature.
class AndroidInstaller {
  static const MethodChannel _channel = MethodChannel('doomvpn/updater');

  static Future<bool> compatible(String path) async {
    try {
      return await _channel.invokeMethod<bool>('compatible', {'path': path}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> canInstall() async {
    try {
      return await _channel.invokeMethod<bool>('canInstall') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> install(String path) async {
    try {
      return await _channel.invokeMethod<bool>('installApk', {
        'path': path,
      }) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openInstallSettings() async {
    try {
      await _channel.invokeMethod<void>('openInstallSettings');
    } catch (_) {
      // The setting screen is best-effort; the caller shows manual guidance.
    }
  }
}
