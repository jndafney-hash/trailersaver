/// Which build this is. The GitHub build passes these in
/// (`--dart-define=APP_BUILD=<run number>`); a local build reports 0.
class AppVersion {
  static const build = int.fromEnvironment('APP_BUILD');
  static const commit = String.fromEnvironment('APP_COMMIT');

  static String get label => build == 0 ? 'Development build' : 'Build $build';
}
