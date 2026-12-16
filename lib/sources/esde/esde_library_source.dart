import 'dart:io';
import 'dart:isolate';

import '../../core/library_source.dart';
import '../../core/log.dart';
import '../../core/models/game.dart';
import '../../core/models/install_state.dart';
import '../../core/models/launch_target.dart';
import '../../core/models/store.dart';
import '../../core/models/trailer.dart';
import '../../core/result.dart';
import '../../services/launch_uris.dart';
import 'esde_command.dart';
import 'esde_config.dart';

/// Where ES-DE keeps things on this device.
class EsdePaths {
  final String esdeDir; // .../ES-DE
  final String romRoot; // ROMs folder (ES-DE setting, default <storage>/ROMs)
  final String mediaRoot; // downloaded_media (or the custom media folder)
  const EsdePaths({required this.esdeDir, required this.romRoot, required this.mediaRoot});

  /// Reads ES-DE's settings in [esdeDir]. [storageRoot]: the storage the
  /// folder is on, for ES-DE's default ROMs location.
  static EsdePaths fromDir(String esdeDir, {required String storageRoot}) {
    String? rom;
    String? media;
    try {
      final f = File('$esdeDir/settings/es_settings.xml');
      if (f.existsSync()) {
        final s = parseEsSettings(f.readAsStringSync());
        rom = s.romDirectory;
        media = s.mediaDirectory;
      }
    } catch (e) {
      log('ES-DE settings unreadable', error: e);
    }
    String fix(String p) => p.replaceAll('%ESPATH%', esdeDir).replaceAll('\\', '/');
    return EsdePaths(
      esdeDir: esdeDir,
      romRoot: rom == null ? '$storageRoot/ROMs' : fix(rom),
      mediaRoot: media == null ? '$esdeDir/downloaded_media' : fix(media),
    );
  }

  static bool looksLikeEsde(String dir) =>
      Directory('$dir/gamelists').existsSync() || Directory('$dir/settings').existsSync();
}

/// A game found on disk, before deciding how to launch it.
class ScannedGame {
  final String system;
  final String systemName; // full name
  final String relPath; // inside the system folder
  final String romPath;
  final String title;
  final String? video;
  final String? altEmulator;

  /// DroidDeck game file (`.steam`, `.epic`, ...): its extension and the id inside.
  final String? droidDeckExt;
  final String? droidDeckId;

  const ScannedGame({
    required this.system,
    required this.systemName,
    required this.relPath,
    required this.romPath,
    required this.title,
    this.video,
    this.altEmulator,
    this.droidDeckExt,
    this.droidDeckId,
  });
}

const droidDeckPackage = 'com.droiddeck.launcher';

/// Files DroidDeck writes for each installed game ("Frontend files").
const droidDeckExtensions = {
  '.steam': Store.steam,
  '.epic': Store.epic,
  '.gog': Store.gog,
  '.amazon': Store.amazon,
  '.xbox': Store.xbox,
  '.ubisoft': Store.ubisoft,
  '.ea': Store.ea,
  '.battlenet': Store.battlenet,
  '.rockstar': Store.other,
  '.itch': Store.other,
  '.gamejolt': Store.other,
};

const _videoExtensions = {'.mp4', '.mkv', '.webm', '.avi', '.mov', '.m4v', '.wmv'};

/// Finds playable games: ROM files that have a downloaded video, plus
/// DroidDeck game files (their trailers can come from Steam). Pure file
/// reading, run in a background isolate.
List<ScannedGame> scanEsde(Map<String, EsdeSystem> systems, EsdePaths paths) {
  final found = <ScannedGame>[];
  for (final system in systems.values) {
    final romFolder = system.romFolder(paths.romRoot);
    if (!Directory(romFolder).existsSync()) continue;

    final gamelist = _gamelist(paths, system.name, romFolder);
    final videos = _videos('${paths.mediaRoot}/${system.name}/videos');
    final ddExts = system.extensions.intersection(droidDeckExtensions.keys.toSet());
    if (videos.isEmpty && ddExts.isEmpty) continue;

    for (final (rel, isFile) in _roms(romFolder, system.extensions)) {
      final entry = gamelist.byPath[rel];
      if (entry?.hidden ?? false) continue;
      final dot = rel.lastIndexOf('.');
      final stem = dot > rel.lastIndexOf('/') ? rel.substring(0, dot) : rel;
      final ext = dot > rel.lastIndexOf('/') ? rel.substring(dot).toLowerCase() : '';
      final video = videos[stem];
      final isDroidDeck = isFile && droidDeckExtensions.containsKey(ext);
      if (video == null && !isDroidDeck) continue;
      String? ddId;
      if (isDroidDeck) {
        try {
          ddId = File('$romFolder/$rel').readAsStringSync().trim().split(RegExp(r'\s')).first;
        } catch (_) {}
        if (ddId == null || ddId.isEmpty) continue;
      }
      found.add(
        ScannedGame(
          system: system.name,
          systemName: system.fullName,
          relPath: rel,
          romPath: '$romFolder/$rel',
          title: entry?.name ?? stem.split('/').last,
          video: video,
          altEmulator: entry?.altEmulator ?? gamelist.alternativeEmulator,
          droidDeckExt: isDroidDeck ? ext : null,
          droidDeckId: ddId,
        ),
      );
    }
  }
  return found;
}

Gamelist _gamelist(EsdePaths paths, String system, String romFolder) {
  for (final f in [
    File('${paths.esdeDir}/gamelists/$system/gamelist.xml'),
    File('$romFolder/gamelist.xml'), // ES-DE's legacy location
  ]) {
    try {
      if (f.existsSync()) return Gamelist.parse(f.readAsStringSync());
    } catch (e) {
      log('Gamelist unreadable: ${f.path}', error: e);
    }
  }
  return Gamelist.empty;
}

/// Video files under [dir]: path without extension (relative) → full path.
Map<String, String> _videos(String dir) {
  final result = <String, String>{};
  final root = Directory(dir);
  if (!root.existsSync()) return result;
  try {
    for (final f in root.listSync(recursive: true, followLinks: false)) {
      if (f is! File) continue;
      final rel = f.path.substring(dir.length + 1).replaceAll('\\', '/');
      final dot = rel.lastIndexOf('.');
      if (dot < 0 || !_videoExtensions.contains(rel.substring(dot).toLowerCase())) continue;
      result[rel.substring(0, dot)] = f.path;
    }
  } catch (e) {
    log('Video folder unreadable: $dir', error: e);
  }
  return result;
}

/// Game files in a system folder: (relative path, is a file). Like ES-DE,
/// a folder whose name ends in a game extension (e.g. `Game.ps3`) is one
/// game; other folders are looked into, a few levels deep.
List<(String, bool)> _roms(String folder, Set<String> extensions) {
  final result = <(String, bool)>[];
  void walk(Directory dir, String prefix, int depth) {
    List<FileSystemEntity> items;
    try {
      items = dir.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final item in items) {
      final name = item.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (name.startsWith('.')) continue;
      final rel = prefix.isEmpty ? name : '$prefix/$name';
      final dot = name.lastIndexOf('.');
      final ext = dot > 0 ? name.substring(dot).toLowerCase() : '';
      if (item is File) {
        if (extensions.contains(ext)) result.add((rel, true));
      } else if (item is Directory) {
        if (extensions.contains(ext)) {
          result.add((rel, false));
        } else if (depth < 4) {
          walk(item, rel, depth + 1);
        }
      }
    }
  }

  walk(Directory(folder), '', 0);
  return result;
}

/// Games from ES-DE on Android: every game with a downloaded video plays
/// that video (no internet needed); DroidDeck game files play their Steam
/// trailer. Launching works like ES-DE: same emulator, same settings.
class EsdeLibrarySource implements LibrarySource {
  final EsdePaths paths;
  final String bundledSystems;
  final String bundledFindRules;

  /// Which of these Android packages are installed.
  final Future<Set<String>> Function(Set<String> packages) installed;

  EsdeLibrarySource({
    required this.paths,
    required this.bundledSystems,
    required this.bundledFindRules,
    required this.installed,
  });

  @override
  String get id => 'esde';
  @override
  String get displayName => 'ES-DE';

  List<Game>? _last;

  @override
  Future<Result<List<Game>>> loadGames({bool forceRefresh = false}) async {
    if (_last != null && !forceRefresh) return Ok(_last!);
    try {
      final systems = parseSystems(bundledSystems);
      final rules = parseFindRules(bundledFindRules);
      // The user's own additions/overrides, like ES-DE does.
      final customSystems = File('${paths.esdeDir}/custom_systems/es_systems.xml');
      if (customSystems.existsSync()) {
        systems.addAll(parseSystems(customSystems.readAsStringSync()));
      }
      final customRules = File('${paths.esdeDir}/custom_systems/es_find_rules.xml');
      if (customRules.existsSync()) rules.addAll(parseFindRules(customRules.readAsStringSync()));

      final p = paths;
      final scanned = await Isolate.run(() => scanEsde(systems, p));
      final packages = {
        droidDeckPackage,
        for (final list in rules.values)
          for (final c in list) c.split('/').first,
      };
      final have = await installed(packages);
      final games = [
        for (final s in scanned) gameFor(s, systems[s.system]!, rules, have.contains, p.romRoot),
      ];
      log(
        'ES-DE: ${games.length} games from ${scanned.map((s) => s.system).toSet().length} systems',
      );
      if (games.isEmpty) {
        return const Err(
          Failure(
            FailureKind.notFound,
            'No ES-DE games with videos found. In ES-DE, use the scraper to download '
            'media (videos) for your games.',
          ),
        );
      }
      return Ok(_last = games);
    } catch (e) {
      log('ES-DE scan failed', error: e);
      return Err(Failure(FailureKind.badResponse, 'Couldn\'t read ES-DE: $e'));
    }
  }

  Future<Map<Store, int>> countByStore() async {
    final games = (await loadGames()).valueOrNull ?? const [];
    final counts = <Store, int>{};
    for (final g in games) {
      counts[g.store] = (counts[g.store] ?? 0) + 1;
    }
    return counts;
  }

  /// Turns a scanned file into a [Game], choosing how to launch it.
  static Game gameFor(
    ScannedGame s,
    EsdeSystem system,
    Map<String, List<String>> rules,
    bool Function(String) isInstalled,
    String romRoot,
  ) {
    final command = system.commandFor(s.altEmulator);
    final built = command == null
        ? const EsdeLaunchProblem('ES-DE has no launch command for this system.')
        : buildIntent(
            command,
            EsdeLaunchContext(
              romPath: s.romPath,
              romRoot: romRoot,
              findRules: rules,
              isInstalled: isInstalled,
              readFile: (path) {
                try {
                  return File(path).readAsStringSync();
                } catch (_) {
                  return null;
                }
              },
            ),
          );
    final trailers = [if (s.video != null) Trailer(url: s.video!, title: s.title)];

    final ddExt = s.droidDeckExt;
    if (ddExt != null) {
      // A DroidDeck game file: start it through DroidDeck (ES-DE itself
      // doesn't know DroidDeck); without DroidDeck, the way ES-DE is set up.
      final store = droidDeckExtensions[ddExt]!;
      final viaDroidDeck = LaunchUris.droidDeck(
        s.droidDeckId!,
        source: ddExt.substring(1).toUpperCase(),
      );
      final launch = isInstalled(droidDeckPackage) || built is! IntentLaunch ? viaDroidDeck : built;
      return Game(
        sourceId: 'esde',
        id: store == Store.steam ? s.droidDeckId! : s.title,
        title: s.title,
        store: store,
        launch: launch,
        trailers: trailers,
        installState: InstallState.installed,
      );
    }
    return Game(
      sourceId: 'esde',
      id: '${s.system}/${s.relPath}',
      title: s.title,
      store: Store.emulated,
      platform: s.systemName,
      launch: built is IntentLaunch ? built : UnavailableLaunch('$built'),
      trailers: trailers,
      installState: InstallState.installed,
    );
  }
}
