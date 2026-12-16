import 'dart:io';

import 'package:url_launcher/url_launcher_string.dart';

import '../platform/android_bridge.dart';

import '../core/log.dart';
import '../core/models/launch_target.dart';
import '../core/result.dart';
import 'launch_uris.dart';

/// Starts games. URIs go to whatever app registered the scheme (Steam,
/// Epic, ...); commands are started as detached processes (emulators).
class Launcher {
  Future<Result<void>> launch(LaunchTarget target) async {
    log('Launching $target');
    try {
      switch (target) {
        // Android has no Steam app: Steam games start through DroidDeck.
        case UriLaunch(:final uri) when Platform.isAndroid && uri.startsWith('steam://'):
          final id = RegExp(r'(\d+)$').firstMatch(uri)?.group(1);
          if (id == null) return Err(Failure(FailureKind.invalidInput, 'Bad Steam link $uri'));
          return await launch(LaunchUris.droidDeck(id));
        case UriLaunch(:final uri, :final scheme):
          final ok = await launchUrlString(uri, mode: LaunchMode.externalApplication);
          return ok
              ? const Ok(null)
              : Err(
                  Failure(
                    FailureKind.notFound,
                    'Nothing is installed to open $scheme:// links. Is the launcher installed?',
                  ),
                );
        case IntentLaunch():
          final problem = await AndroidBridge.launch(target.toMap());
          if (problem == null) return const Ok(null);
          return Err(Failure(FailureKind.notFound, _explain(target, problem)));
        case UnavailableLaunch(:final reason):
          return Err(Failure(FailureKind.notFound, reason));
        case CommandLaunch(:final executable, :final arguments, :final workingDirectory):
          await Process.start(
            executable,
            arguments,
            workingDirectory: workingDirectory,
            mode: ProcessStartMode.detached,
          );
          return const Ok(null);
      }
    } catch (e) {
      log('Launch failed', error: e);
      return Err(Failure(FailureKind.notFound, 'Could not start the game: $e'));
    }
  }

  static String _explain(IntentLaunch target, String problem) {
    if (target.action == 'com.droiddeck.launcher.LAUNCH_GAME' && problem.contains('No Activity')) {
      return 'DroidDeck isn\'t installed.';
    }
    return 'Couldn\'t start the game: $problem';
  }
}
