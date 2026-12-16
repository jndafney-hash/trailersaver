import 'dart:io';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// Window control. Desktop uses window_manager; Android has no windows, so
/// it uses system UI modes instead. Keep all platform checks in this file.
class AppWindow {
  static bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// [screensaver]: started by Windows as a screensaver, so open straight
  /// into fullscreen, above everything, with no taskbar button.
  static Future<void> init({bool screensaver = false}) async {
    if (_isDesktop) {
      await windowManager.ensureInitialized();
      await windowManager.waitUntilReadyToShow(
        WindowOptions(
          title: 'TrailerSaver',
          backgroundColor: const Color(0xFF000000),
          fullScreen: screensaver,
          alwaysOnTop: screensaver,
          skipTaskbar: screensaver,
        ),
        () async {
          await windowManager.show();
          await windowManager.focus();
        },
      );
    }
  }

  static Future<void> setFullScreen(bool on) async {
    if (_isDesktop) {
      await windowManager.setFullScreen(on);
      if (on) await windowManager.focus();
    } else {
      await SystemChrome.setEnabledSystemUIMode(
          on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    }
  }

  static Future<void> quit() async {
    if (_isDesktop) {
      await windowManager.destroy();
    } else {
      await SystemNavigator.pop();
    }
  }
}
