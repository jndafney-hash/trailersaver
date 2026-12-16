import 'dart:io';

import 'package:flutter/services.dart';

import '../core/log.dart';

/// Calls into the Android side of the app (MainActivity.kt). Every call is
/// safe to make on other platforms: it just answers "no".
abstract final class AndroidBridge {
  static const _channel = MethodChannel('trailersaver/android');

  static bool get available => Platform.isAndroid;

  static Future<T?> _call<T>(String method, [Object? args]) async {
    if (!available) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (e) {
      log('Android $method failed', error: e);
      return null;
    }
  }

  /// "All files access", needed to read ES-DE's folders and ROMs.
  static Future<bool> hasFileAccess() async => await _call<bool>('hasFileAccess') ?? false;

  /// Opens Android's "All files access" page for TrailerSaver.
  static Future<void> requestFileAccess() => _call<void>('requestFileAccess');

  /// Internal storage and SD cards, e.g. /storage/emulated/0.
  static Future<List<String>> storageRoots() async =>
      (await _call<List<Object?>>('storageRoots'))?.whereType<String>().toList() ??
      const ['/storage/emulated/0'];

  /// Which of [packages] are installed.
  static Future<Set<String>> installedPackages(Set<String> packages) async =>
      (await _call<List<Object?>>(
        'installedPackages',
        packages.toList(),
      ))?.whereType<String>().toSet() ??
      const {};

  /// Starts an app with an intent ([IntentLaunch.toMap]). Null = started,
  /// otherwise the reason it couldn't be.
  static Future<String?> launch(Map<String, Object?> intent) async {
    if (!available) return 'Only available on Android.';
    try {
      await _channel.invokeMethod<void>('launch', intent);
      return null;
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    }
  }

  /// Whether some emulators' "storage access" to [path] is granted (ES-DE's
  /// %ROMSAF%, used by e.g. Cemu, Dolphin, DuckStation).
  static Future<bool> hasFolderAccess(String path) async =>
      await _call<bool>('hasFolderAccess', path) ?? false;

  /// Asks the user to allow access to [path] (Android's folder picker).
  static Future<bool> requestFolderAccess(String path) async =>
      await _call<bool>('requestFolderAccess', path) ?? false;

  /// Stops the screen dimming and sleeping while trailers play.
  static Future<void> keepScreenOn(bool on) => _call<void>('keepScreenOn', on);

  /// Closes TrailerSaver: the app, or the screensaver when running as one.
  static Future<void> quit() => _call<void>('quit');

  /// Android's screensaver settings, as far as they can be read.
  static Future<ScreensaverInfo> screensaverInfo() async {
    final m = await _call<Map<Object?, Object?>>('screensaverInfo') ?? const {};
    final timeout = m['timeoutMs'];
    return ScreensaverInfo(
      enabled: m['enabled'] as bool?,
      chosen: m['chosen'] as bool?,
      timeoutMinutes: timeout is int && timeout > 0 ? (timeout / 60000).round() : null,
      canSetTimeout: m['canWrite'] == true,
    );
  }

  /// Opens Android's "Screen saver" page (Display settings if missing).
  static Future<void> openScreensaverSettings() => _call<void>('openScreensaverSettings');

  /// Sets the screen timeout, after which Android starts the screensaver.
  /// False if TrailerSaver may not yet (Android's "Modify system settings"
  /// page opens so the user can allow it).
  static Future<bool> setScreenTimeout(int minutes) async =>
      await _call<bool>('setScreenTimeout', minutes) ?? false;

  /// Plugged in / charging.
  static Future<bool?> isCharging() => _call<bool>('isCharging');

  /// Opens Android's installer for a downloaded update. Null = opened.
  static Future<String?> installApk(String path) async {
    if (!available) return 'Only available on Android.';
    try {
      await _channel.invokeMethod<void>('installApk', path);
      return null;
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    }
  }
}

class ScreensaverInfo {
  /// Null when Android doesn't tell apps.
  final bool? enabled;
  final bool? chosen;
  final int? timeoutMinutes;
  final bool canSetTimeout;
  const ScreensaverInfo({
    this.enabled,
    this.chosen,
    this.timeoutMinutes,
    this.canSetTimeout = false,
  });
}
