import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../core/log.dart';
import '../core/result.dart';
import '../services/downloader.dart';
import '../services/updates.dart';
import 'android_bridge.dart';

/// Android self-update: download the new APK and open Android's installer.
/// Android asks once to allow TrailerSaver to install apps, then shows its
/// normal "Update" screen. Settings, favorites and saved trailers are kept.
abstract final class AndroidUpdater {
  static bool get isSupported => Platform.isAndroid;

  /// Matches [UpdateInstaller].
  static Future<Result<void>> install(
    http.Client client,
    UpdateInfo info,
    void Function(double) onProgress,
  ) async {
    final url = info.apkUrl;
    if (url == null) {
      return const Err(Failure(FailureKind.notFound, 'This build has no Android app.'));
    }
    try {
      final file = File('${(await getTemporaryDirectory()).path}/TrailerSaver-update.apk');
      await downloadTo(
        client,
        url,
        file,
        idleTimeout: const Duration(seconds: 60),
        onProgress: (got, total) {
          if (total != null && total > 0) onProgress((got / total).clamp(0, 1));
        },
      );
      final problem = await AndroidBridge.installApk(file.path);
      if (problem != null) return Err(Failure(FailureKind.invalidInput, problem));
      log('Update ${info.build}: installer opened');
      return const Ok(null);
    } on DownloadException catch (e) {
      return Err(Failure(FailureKind.network, 'Download failed: ${e.message}'));
    }
  }
}
