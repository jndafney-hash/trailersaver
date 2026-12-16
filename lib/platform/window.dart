import 'dart:io';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'android_bridge.dart';
import 'monitors.dart';

/// Window control. Desktop uses window_manager; Android has no windows, so
/// it uses system UI modes instead. Keep all platform checks in this file.
class AppWindow {
  static bool get _isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// [screensaver]: started by Windows as a screensaver (or as an extra
  /// monitor's player), so open straight into fullscreen, above everything,
  /// with no taskbar button. [monitorId]: the monitor to open on.
  /// [takeFocus]: false for extra monitors, so keys keep going to the main one.
  static Future<void> init({
    bool screensaver = false,
    String? monitorId,
    bool takeFocus = true,
  }) async {
    if (_isDesktop) {
      await windowManager.ensureInitialized();
      final moveFirst = screensaver && monitorId != null;
      await windowManager.waitUntilReadyToShow(
        WindowOptions(
          title: 'TrailerSaver',
          backgroundColor: const Color(0xFF000000),
          fullScreen: screensaver && !moveFirst,
          alwaysOnTop: screensaver,
          skipTaskbar: screensaver,
        ),
        () async {
          if (moveFirst) {
            final monitor = (await Monitors.all()).where((m) => m.id == monitorId).firstOrNull;
            if (monitor != null) await _moveTo(monitor);
            await windowManager.setFullScreen(true);
          }
          await windowManager.show();
          if (takeFocus) await windowManager.focus();
        },
      );
    }
  }

  static Rect? _boundsBeforeFullScreen;

  /// Fullscreen (on [monitor] if given) or back to the normal window.
  static Future<void> setFullScreen(bool on, {Monitor? monitor}) async {
    if (_isDesktop) {
      if (on) {
        _boundsBeforeFullScreen = await windowManager.getBounds();
        if (monitor != null) await _moveTo(monitor);
        await windowManager.setAlwaysOnTop(true);
        await windowManager.setFullScreen(true);
        await windowManager.focus();
      } else {
        await windowManager.setFullScreen(false);
        await windowManager.setAlwaysOnTop(false);
        final before = _boundsBeforeFullScreen;
        if (before != null) await windowManager.setBounds(before);
      }
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
      await AndroidBridge.keepScreenOn(on);
    }
  }

  static Future<void> focus() async {
    if (_isDesktop) await windowManager.focus();
  }

  /// Puts the (normal-sized) window in the middle of [monitor], so going
  /// fullscreen fills that monitor. Windows picks the monitor the window
  /// is mostly on, so being roughly centred is all that matters.
  static Future<void> _moveTo(Monitor monitor) async {
    final ratio = await _ratio();
    const size = Size(640, 360);
    final centre = monitor.bounds.center / ratio;
    await windowManager.setFullScreen(false);
    await windowManager.setBounds(
      Rect.fromCenter(center: centre, width: size.width, height: size.height),
    );
  }

  static Future<double> _ratio() async {
    try {
      return windowManager.getDevicePixelRatio();
    } catch (_) {
      return 1;
    }
  }

  static Future<void> quit() async {
    if (_isDesktop) {
      await windowManager.destroy();
    } else if (AndroidBridge.available) {
      await AndroidBridge.quit(); // also ends the screensaver
    } else {
      await SystemNavigator.pop();
    }
  }
}
