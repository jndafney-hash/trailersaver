import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/log.dart';
import '../core/net/http_fetcher.dart';
import '../core/result.dart';

/// A newer build on GitHub.
class UpdateInfo {
  final int build;
  final String notes;
  final Uri zipUrl;
  final int? zipBytes;

  /// SHA-256 of the zip (lowercase hex), checked before installing.
  final String? zipSha256;

  /// The Android app, when the build includes one.
  final Uri? apkUrl;
  final String? apkSha256;
  const UpdateInfo({
    required this.build,
    required this.notes,
    required this.zipUrl,
    this.zipBytes,
    this.zipSha256,
    this.apkUrl,
    this.apkSha256,
  });

  /// Downloads only come from the same secure site as `version.json`
  /// (GitHub), whatever the file says.
  static Uri? _sameSite(Uri versionUrl, Object? name) {
    if (name is! String || name.isEmpty) return null;
    final url = versionUrl.resolve(name);
    return url.scheme == 'https' && url.host == versionUrl.host ? url : null;
  }

  static String? _sha(Object? v) =>
      v is String && RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(v) ? v.toLowerCase() : null;

  /// Parses the `version.json` the GitHub build publishes next to the zip.
  static UpdateInfo? parse(Object? json, Uri versionUrl) {
    if (json is! Map) return null;
    final build = (json['build'] as num?)?.toInt();
    final zip = _sameSite(versionUrl, json['zip']);
    if (build == null || zip == null) return null;
    return UpdateInfo(
      build: build,
      notes: '${json['notes'] ?? ''}'.trim(),
      zipUrl: zip,
      zipBytes: (json['zipBytes'] as num?)?.toInt(),
      zipSha256: _sha(json['zipSha256']),
      apkUrl: _sameSite(versionUrl, json['apk']),
      apkSha256: _sha(json['apkSha256']),
    );
  }
}

enum UpdateState { idle, checking, upToDate, available, downloading, installing, error }

/// Downloads [info]'s zip and hands it to the platform installer, which
/// restarts the app. Reports download progress 0–1.
typedef UpdateInstaller = Future<Result<void>> Function(
  http.Client client,
  UpdateInfo info,
  void Function(double progress) onProgress,
);

/// "Check for updates" in settings.
class Updates extends ChangeNotifier {
  static final versionUrl = Uri.parse(
    'https://github.com/jndafney-hash/trailersaver/releases/download/latest/version.json',
  );

  final HttpFetcher fetcher;
  final int currentBuild;

  /// Null where self-update isn't possible (not Windows).
  final UpdateInstaller? installer;

  Updates({
    required this.fetcher,
    required this.currentBuild,
    this.installer,
    this.installPath,
    this.locationProblem,
    this.lastResult,
    this.openFolder,
    this.readLog,
    this.requireApk = false,
  });

  /// Android: only builds that include the Android app count.
  final bool requireApk;

  /// Where TrailerSaver is installed (shown in settings).
  final String? installPath;

  /// Why self-update can't work from there (temp folder, Program Files).
  final String? locationProblem;

  /// The outcome of the previous update: (installed?, message).
  final (bool, String)? lastResult;

  final Future<void> Function()? openFolder;

  /// Recent notes from starting and updating (where TrailerSaver ran from,
  /// what the last update did), to find out why updates don't stick.
  final String Function()? readLog;

  UpdateState state = UpdateState.idle;
  UpdateInfo? available;
  double progress = 0;
  String? error;

  bool get supported => installer != null;

  Future<void> check() async {
    if (state == UpdateState.checking ||
        state == UpdateState.downloading ||
        state == UpdateState.installing) {
      return;
    }
    _set(UpdateState.checking);
    final result = await fetcher.getJson(versionUrl);
    switch (result) {
      case Ok(:final value):
        final info = UpdateInfo.parse(value, versionUrl);
        if (info == null) {
          error = 'The update information looked wrong. Try again later.';
          _set(UpdateState.error);
        } else if (info.build > currentBuild && (!requireApk || info.apkUrl != null)) {
          available = info;
          _set(UpdateState.available);
        } else {
          available = null;
          _set(UpdateState.upToDate);
        }
      case Err(:final failure):
        log('Update check failed: $failure');
        error = switch (failure.kind) {
          FailureKind.network => 'Couldn\'t reach GitHub. Check your internet connection.',
          FailureKind.badResponse || FailureKind.notFound =>
            'No updates found on GitHub. (The TrailerSaver repository must be public.)',
          _ => 'Couldn\'t check for updates (${failure.message}).',
        };
        _set(UpdateState.error);
    }
  }

  /// Downloads and installs [available]; on success the app restarts.
  Future<void> install() async {
    final info = available;
    final run = installer;
    if (info == null || run == null || state == UpdateState.downloading) return;
    progress = 0;
    _set(UpdateState.downloading);
    final result = await run(fetcher.client, info, (p) {
      progress = p;
      notifyListeners();
    });
    switch (result) {
      case Ok():
        _set(UpdateState.installing);
      case Err(:final failure):
        error = failure.message;
        _set(UpdateState.error);
    }
  }

  void _set(UpdateState s) {
    state = s;
    notifyListeners();
  }
}
