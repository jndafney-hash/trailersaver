import 'dart:io';

import 'package:url_launcher/url_launcher_string.dart';

import '../core/log.dart';
import '../core/models/launch_target.dart';
import '../core/result.dart';

/// Starts games. URIs go to whatever app registered the scheme (Steam,
/// Epic, ...); commands are started as detached processes (emulators).
class Launcher {
  Future<Result<void>> launch(LaunchTarget target) async {
    log('Launching $target');
    try {
      switch (target) {
        case UriLaunch(:final uri, :final scheme):
          final ok = await launchUrlString(uri, mode: LaunchMode.externalApplication);
          return ok
              ? const Ok(null)
              : Err(Failure(FailureKind.notFound,
                  'Nothing is installed to open $scheme:// links. Is the launcher installed?'));
        case CommandLaunch(:final executable, :final arguments, :final workingDirectory):
          await Process.start(executable, arguments,
              workingDirectory: workingDirectory, mode: ProcessStartMode.detached);
          return const Ok(null);
      }
    } catch (e) {
      log('Launch failed', error: e);
      return Err(Failure(FailureKind.notFound, 'Could not start the game: $e'));
    }
  }
}
