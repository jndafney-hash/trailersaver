import 'dart:isolate';

import '../../core/library_source.dart';
import '../../core/log.dart';
import '../../core/models/game.dart';
import '../../core/models/install_state.dart';
import '../../core/models/launch_target.dart';
import '../../core/models/store.dart';
import '../../core/result.dart';
import '../../services/command_line.dart';
import '../../services/launch_uris.dart';
import 'winhanced_db.dart';

/// Every game in the user's Winhanced library (Steam, Epic, GOG, Xbox,
/// PlayStation, emulators...), read from Winhanced's own database.
///
/// Winhanced has no export or API, so this reads `%LOCALAPPDATA%\Winhanced\
/// library.db` directly, read-only. The format is undocumented and may change
/// with a Winhanced update; any problem returns an [Err] so the app can fall
/// back to other sources.
class WinhancedLibrarySource implements LibrarySource {
  final String dbPath;

  /// Swappable for tests.
  final List<Map<String, Object?>> Function(String path) readRows;

  WinhancedLibrarySource({
    required this.dbPath,
    List<Map<String, Object?>> Function(String path)? readRows,
  }) : readRows = readRows ?? WinhancedDb.readGames;

  @override
  String get id => 'winhanced';

  @override
  String get displayName => 'Winhanced';

  /// Winhanced rows that are tools/apps, not games.
  static const _skippedSources = {'apps', 'xcloud', 'theatre'};

  @override
  Future<Result<List<Game>>> loadGames({bool forceRefresh = false}) async {
    if (!WinhancedDb.exists(dbPath)) {
      return const Err(Failure(FailureKind.notFound, 'Winhanced library not found.'));
    }
    try {
      final path = dbPath;
      final read = readRows;
      // A few thousand rows: read off the UI thread so nothing stutters.
      final rows = identical(read, WinhancedDb.readGames)
          ? await Isolate.run(() => WinhancedDb.readGames(path))
          : read(path);
      final games = rows.map(gameFromRow).nonNulls.toList();
      log('Winhanced: ${games.length} games from ${rows.length} rows');
      if (games.isEmpty) {
        return const Err(Failure(FailureKind.notFound, 'Winhanced library is empty.'));
      }
      return Ok(games);
    } catch (e) {
      log('Could not read Winhanced library', error: e);
      return Err(
        Failure(
          FailureKind.badResponse,
          'Couldn\'t read the Winhanced library (a Winhanced update may have changed it): $e',
        ),
      );
    }
  }

  /// How many games each store has (for the settings screen).
  Future<Map<Store, int>> countByStore() async {
    final result = await loadGames();
    final counts = <Store, int>{};
    for (final g in result.valueOrNull ?? const <Game>[]) {
      counts[g.store] = (counts[g.store] ?? 0) + 1;
    }
    return counts;
  }

  static Store? storeFor(String source) => switch (source.toLowerCase()) {
    'steam' => Store.steam,
    'epic' => Store.epic,
    'gog' => Store.gog,
    'amazon' => Store.amazon,
    'xbox' => Store.xbox,
    'ea' => Store.ea,
    'ubisoft' => Store.ubisoft,
    'battlenet' || 'battle.net' => Store.battlenet,
    'playstation' => Store.playstation,
    'emulators' => Store.emulated,
    'other' => Store.other,
    _ => null,
  };

  static bool _flag(Object? v) => v == 1 || v == true || v == '1';
  static String _text(Object? v) => v is String ? v.trim() : '';

  /// One database row as a [Game], or null for rows to skip (hidden,
  /// catalogue-only, demos, apps, unknown stores).
  static Game? gameFromRow(Map<String, Object?> row) {
    final source = _text(row['source']);
    final id = _text(row['game_id']);
    final title = _text(row['name']);
    if (id.isEmpty || title.isEmpty) return null;
    if (_skippedSources.contains(source.toLowerCase())) return null;
    if (_flag(row['is_hidden']) || _flag(row['is_catalog_only']) || _flag(row['is_demo'])) {
      return null;
    }
    final store = storeFor(source);
    if (store == null) {
      log('Winhanced: skipping unknown store "$source"');
      return null;
    }
    final installed = _flag(row['is_installed']);
    final state = installed ? InstallState.installed : InstallState.notInstalled;

    LaunchTarget launch;
    var action = LaunchAction.play;
    LaunchTarget? fallback;

    if (store == Store.playstation) {
      // Runs on the PS5; only Winhanced can wake it and start Remote Play.
      launch = LaunchUris.winhanced();
      action = LaunchAction.openInWinhanced;
    } else if (store == Store.steam) {
      launch = installed ? LaunchUris.steam(id) : LaunchUris.steamInstall(id);
      action = installed ? LaunchAction.play : LaunchAction.install;
    } else if (!installed) {
      // Winhanced has no link to one game's page, so open the store's own
      // install page where we know it; otherwise Winhanced.
      final page = storeInstallPage(store, id, title, _text(row['launch_command']));
      if (page != null) {
        launch = page;
        action = LaunchAction.install;
        fallback = LaunchUris.winhanced();
      } else {
        launch = LaunchUris.winhanced();
        action = LaunchAction.openInWinhanced;
      }
    } else {
      final target = launchTargetFor(
        command: _text(row['launch_command']),
        args: _text(row['launch_args']),
        workingDir: _text(row['launch_working_dir']),
        executable: _text(row['executable_path']),
      );
      if (target == null) {
        launch = LaunchUris.winhanced();
        action = LaunchAction.openInWinhanced;
      } else {
        launch = target;
        fallback = LaunchUris.winhanced();
      }
    }

    return Game(
      sourceId: 'winhanced',
      id: id,
      title: title,
      store: store,
      launch: launch,
      installState: state,
      action: action,
      fallbackLaunch: fallback,
      platform: _text(row['platform']),
    );
  }

  /// The store's install page for an uninstalled game (Epic, GOG, Xbox),
  /// from Winhanced's id or launch link; null for other stores.
  static LaunchTarget? storeInstallPage(Store store, String id, String title, String command) {
    switch (store) {
      case Store.epic:
        const prefix = 'com.epicgames.launcher://apps/';
        if (command.startsWith(prefix)) {
          final app = command.substring(prefix.length).split('?').first;
          if (app.isNotEmpty) return LaunchUris.epicInstall(app);
        }
        if (RegExp(r'^[\w\-.:%]+$').hasMatch(id)) {
          return LaunchUris.epicInstall(id.contains(':') ? id.replaceAll(':', '%3A') : id);
        }
        return null;
      case Store.gog:
        final digits = RegExp(r'\d{6,}').firstMatch(id)?[0];
        return digits == null ? null : LaunchUris.gog(digits);
      case Store.xbox:
        final c = command.toLowerCase().startsWith('shell:appsfolder\\')
            ? command.substring('shell:appsfolder\\'.length).split('!').first
            : '';
        if (c.contains('_')) return LaunchUris.microsoftStorePfn(c);
        if (id.contains('_') && !id.contains(' ')) {
          return LaunchUris.microsoftStorePfn(id.split('!').first);
        }
        if (RegExp(r'^[0-9A-Za-z]{12}$').hasMatch(id)) {
          return LaunchUris.microsoftStoreProduct(id.toUpperCase());
        }
        return LaunchUris.microsoftStoreSearch(title);
      default:
        return null;
    }
  }

  /// Turns Winhanced's launch fields into something we can start.
  static LaunchTarget? launchTargetFor({
    required String command,
    String args = '',
    String workingDir = '',
    String executable = '',
  }) {
    final cmd = command.isNotEmpty ? command : executable;
    if (cmd.isEmpty) return null;
    if (cmd.toLowerCase().startsWith('shell:')) return LaunchUris.windowsApp(cmd);
    if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*://').hasMatch(cmd)) {
      // Web pages aren't games (Winhanced "apps" use these).
      if (cmd.startsWith('http://') || cmd.startsWith('https://')) return null;
      return UriLaunch(cmd);
    }
    if (cmd.toLowerCase().endsWith('.lnk')) {
      return CommandLaunch('explorer.exe', [cmd]);
    }
    final exe = cmd.startsWith('"') && cmd.endsWith('"') && cmd.length > 1
        ? cmd.substring(1, cmd.length - 1)
        : cmd;
    final slash = exe.lastIndexOf(r'\');
    return CommandLaunch(
      exe,
      args.isEmpty ? const [] : splitWindowsArgs(args),
      workingDirectory: workingDir.isNotEmpty
          ? workingDir
          : (slash > 0 ? exe.substring(0, slash) : null),
    );
  }
}
