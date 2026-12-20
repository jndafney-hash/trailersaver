import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'core/app_version.dart';
import 'services/app_log.dart';
import 'platform/app_home.dart';
import 'platform/extra_monitors.dart';
import 'platform/idle_watcher.dart';
import 'platform/window.dart';

/// Command-line flags. Windows passes `/s` to run a screensaver, `/c` to
/// configure it and `/p <hwnd>` for the small preview, which we don't draw.
class LaunchArgs {
  final bool screensaver;
  final bool preview;

  /// Started by the main TrailerSaver to play on another monitor.
  final bool child;
  final String? monitor;
  final int? parent;

  LaunchArgs(List<String> args)
    : screensaver = args.any((a) => _is(a, '/s') || a == '--play'),
      preview = args.any((a) => _is(a, '/p')),
      child = args.contains('--child'),
      monitor = _value(args, '--monitor='),
      parent = int.tryParse(_value(args, '--parent=') ?? '');

  static String? _value(List<String> args, String prefix) =>
      args.where((a) => a.startsWith(prefix)).map((a) => a.substring(prefix.length)).firstOrNull;

  static bool _is(String arg, String flag) =>
      arg.toLowerCase() == flag || arg.toLowerCase().startsWith('$flag:');
}

Future<void> main(List<String> args) async {
  final launch = LaunchArgs(args);
  // Windows' little preview monitor: we don't draw one, just quit (returning
  // from main would leave an empty window open).
  if (launch.preview) exit(0);
  AppHome.noteStart(args);

  // Any copy of TrailerSaver opens the newest one, from its home folder.
  if (!args.contains('--child') && await AppHome.handOver(args)) exit(0);

  WidgetsFlutterBinding.ensureInitialized();
  // Background idle timer (Windows): no window, no player.
  if (args.contains('--watch') && IdleWatcher.isSupported) return IdleWatcher.run();
  AppLog.init(await getApplicationSupportDirectory());
  AppLog.note(
    'Started ${AppVersion.label}${launch.screensaver ? ' (screensaver)' : ''}'
    '${launch.child ? ' on an extra monitor' : ''}',
  );
  // Any crash ends up in the playback log (a black screensaver otherwise
  // leaves no trace).
  final flutterError = FlutterError.onError;
  FlutterError.onError = (d) {
    AppLog.note('Error: ${d.exceptionAsString()}');
    flutterError?.call(d);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    AppLog.note('Error: $e');
    return false;
  };
  MediaKit.ensureInitialized();
  final child = launch.child && launch.monitor != null;
  if (child && launch.parent != null) ExtraMonitors.exitWhenParentGone(launch.parent!);
  await AppWindow.init(
    screensaver: launch.screensaver || child,
    monitorId: child ? launch.monitor : null,
    takeFocus: !child,
  );
  AppLog.note('Window ready');
  if (launch.screensaver && !child && args.any((a) => a.toLowerCase().startsWith('/s'))) {
    IdleWatcher.note('Trailers window opened');
  }

  final services = await AppServices.create(
    await getApplicationSupportDirectory(),
    extraCopy: child,
  );
  AppLog.note('Services ready');
  runApp(
    TrailerSaverApp(
      services: services,
      screensaverMode: launch.screensaver || child,
      extraCopy: child,
    ),
  );
}
