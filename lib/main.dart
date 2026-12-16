import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'platform/window.dart';

/// Command-line flags. Windows passes `/s` to run a screensaver, `/c` to
/// configure it and `/p <hwnd>` for the small preview, which we don't draw.
class LaunchArgs {
  final bool screensaver;
  final bool preview;

  LaunchArgs(List<String> args)
      : screensaver = args.any((a) => _is(a, '/s') || a == '--play'),
        preview = args.any((a) => _is(a, '/p'));

  static bool _is(String arg, String flag) =>
      arg.toLowerCase() == flag || arg.toLowerCase().startsWith('$flag:');
}

Future<void> main(List<String> args) async {
  final launch = LaunchArgs(args);
  // Windows' little preview monitor: we don't draw one, just quit (returning
  // from main would leave an empty window open).
  if (launch.preview) exit(0);

  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await AppWindow.init(screensaver: launch.screensaver);

  final services = await AppServices.create(await getApplicationSupportDirectory());
  runApp(TrailerSaverApp(services: services, screensaverMode: launch.screensaver));
}
