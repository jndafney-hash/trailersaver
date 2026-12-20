import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:trailersaver/core/models/game.dart';
import 'package:trailersaver/core/models/install_state.dart';
import 'package:trailersaver/core/models/launch_target.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/sources/winhanced/winhanced_db.dart';
import 'package:trailersaver/sources/winhanced/winhanced_library_source.dart';

Map<String, Object?> row(
  String source,
  String id,
  String name, {
  int installed = 1,
  String? cmd,
  String? args,
  String? platform,
  int hidden = 0,
  int catalog = 0,
  int demo = 0,
}) => {
  'source': source,
  'game_id': id,
  'name': name,
  'platform': platform,
  'is_installed': installed,
  'is_hidden': hidden,
  'is_catalog_only': catalog,
  'is_demo': demo,
  'launch_command': cmd,
  'launch_args': args,
};

void main() {
  group('gameFromRow', () {
    test('Steam: play when installed, install dialog when not', () {
      final a = WinhancedLibrarySource.gameFromRow(
        row('Steam', '620', 'Portal 2', cmd: 'steam://rungameid/620'),
      )!;
      expect(a.store, Store.steam);
      expect((a.launch as UriLaunch).uri, 'steam://rungameid/620');
      expect(a.action, LaunchAction.play);
      expect(a.key, 'steam:620');
      final b = WinhancedLibrarySource.gameFromRow(row('Steam', '570', 'Dota 2', installed: 0))!;
      expect((b.launch as UriLaunch).uri, 'steam://install/570');
      expect(b.action, LaunchAction.install);
      expect(b.installState, InstallState.notInstalled);
    });

    test('PlayStation and unknown uninstalled stores open Winhanced', () {
      for (final r in [
        row('PlayStation', 'ps1', 'Astro Bot', installed: 1),
        row('Amazon', 'amzn1.x', 'Some Game', installed: 0),
        row('GOG', 'not-a-number', 'Witcher', installed: 0),
      ]) {
        final g = WinhancedLibrarySource.gameFromRow(r)!;
        expect(g.action, LaunchAction.openInWinhanced, reason: r['source'] as String);
        expect((g.launch as UriLaunch).uri, 'winhanced://');
      }
      expect(WinhancedLibrarySource.gameFromRow(row('PlayStation', 'p', 'X'))!.systemLabel, 'PS5');
    });

    test('uninstalled Epic/GOG/Xbox open the store install page', () {
      String uri(Map<String, Object?> r) {
        final g = WinhancedLibrarySource.gameFromRow(r)!;
        expect(g.action, LaunchAction.install);
        expect((g.fallbackLaunch as UriLaunch).uri, 'winhanced://');
        return (g.launch as UriLaunch).uri;
      }

      expect(
        uri(
          row(
            'Epic',
            'abc',
            'Control',
            installed: 0,
            cmd: 'com.epicgames.launcher://apps/ns%3Aid%3AControl?action=launch&silent=true',
          ),
        ),
        'com.epicgames.launcher://apps/ns%3Aid%3AControl?action=install',
      );
      expect(
        uri(row('Epic', 'Fortnite', 'Fortnite', installed: 0)),
        'com.epicgames.launcher://apps/Fortnite?action=install',
      );
      expect(
        uri(row('GOG', '1207658924', 'Witcher', installed: 0)),
        'goggalaxy://openGameView/1207658924',
      );
      expect(
        uri(
          row(
            'Xbox',
            'x',
            'Halo',
            installed: 0,
            cmd: r'shell:AppsFolder\Microsoft.Halo_8wekyb3d8bbwe!App',
          ),
        ),
        'ms-windows-store://pdp/?PFN=Microsoft.Halo_8wekyb3d8bbwe',
      );
      expect(
        uri(row('Xbox', '9NBLGGH4R315', 'Halo', installed: 0)),
        'ms-windows-store://pdp/?ProductId=9NBLGGH4R315',
      );
      expect(
        uri(row('Xbox', 'weird id', 'Halo Infinite', installed: 0)),
        'ms-windows-store://search/?query=Halo+Infinite',
      );
    });

    test('installed Epic uses its launch link, Winhanced as fallback', () {
      final g = WinhancedLibrarySource.gameFromRow(
        row(
          'Epic',
          'abc',
          'Control',
          cmd: 'com.epicgames.launcher://apps/ns%3Aid%3AControl?action=launch&silent=true',
        ),
      )!;
      expect((g.launch as UriLaunch).uri, startsWith('com.epicgames.launcher://'));
      expect((g.fallbackLaunch as UriLaunch).uri, 'winhanced://');
    });

    test('emulators: exe + split args; console name as system label', () {
      final g = WinhancedLibrarySource.gameFromRow(
        row(
          'Emulators',
          'rom-1',
          'Zelda',
          platform: 'SNES',
          cmd: r'C:\Emulators\RetroArch\retroarch.exe',
          args: r'-L "C:\Emulators\RetroArch\cores\snes9x_libretro.dll" "D:\ROMs\SNES\Zelda (USA).sfc"',
        ),
      )!;
      final launch = g.launch as CommandLaunch;
      expect(launch.executable, r'C:\Emulators\RetroArch\retroarch.exe');
      expect(launch.arguments, [
        '-L',
        r'C:\Emulators\RetroArch\cores\snes9x_libretro.dll',
        r'D:\ROMs\SNES\Zelda (USA).sfc',
      ]);
      expect(launch.workingDirectory, r'C:\Emulators\RetroArch');
      expect(g.store, Store.emulated);
      expect(g.systemLabel, 'SNES');
    });

    test('Xbox apps start through explorer shell:AppsFolder', () {
      final g = WinhancedLibrarySource.gameFromRow(
        row(
          'Xbox',
          'x',
          'Slime Rancher',
          cmd: r'shell:AppsFolder\MonomiPark.SlimeRancher_abc!Game',
        ),
      )!;
      final l = g.launch as CommandLaunch;
      expect(l.executable, 'explorer.exe');
      expect(l.arguments, [r'shell:AppsFolder\MonomiPark.SlimeRancher_abc!Game']);
      expect(g.systemLabel, 'Xbox');
    });

    test('skips apps, hidden, catalogue-only, demos and unknown stores', () {
      for (final r in [
        row('Apps', 'yt', 'YouTube', cmd: 'https://www.youtube.com/tv'),
        row('XCloud', 'x', 'Cloud'),
        row('Steam', '1', 'Hidden', hidden: 1),
        row('Xbox', '2', 'Catalog', catalog: 1),
        row('Steam', '3', 'Demo', demo: 1),
        row('Mystery', '4', 'Unknown'),
        row('Steam', '', 'No id'),
      ]) {
        expect(WinhancedLibrarySource.gameFromRow(r), isNull, reason: r['name'] as String);
      }
    });
  });

  test('reads a real SQLite library.db read-only, tolerating extra/missing columns', () async {
    final dir = await Directory.systemTemp.createTemp('winhanced');
    final path = '${dir.path}${Platform.pathSeparator}library.db';
    final db = sqlite3.open(path);
    db.execute('PRAGMA journal_mode=WAL');
    db.execute(
      'CREATE TABLE games (game_id TEXT, source TEXT, name TEXT, is_installed INTEGER, '
      'launch_command TEXT, account_token TEXT, some_future_column TEXT)',
    );
    db.execute(
      "INSERT INTO games VALUES ('620','Steam','Portal 2',1,'steam://rungameid/620','SECRET','x')",
    );
    db.execute(
      "INSERT INTO games VALUES ('yt','Apps','YouTube',1,'https://youtube.com','SECRET','x')",
    );
    db.close();
    final before = dir.listSync().map((f) => f.path).toSet();

    final rows = WinhancedDb.readGames(path);
    expect(rows, hasLength(2));
    expect(rows.first.containsKey('account_token'), isFalse, reason: 'never read');
    expect(dir.listSync().map((f) => f.path).toSet(), before, reason: 'no files created');

    final source = WinhancedLibrarySource(dbPath: path, readRows: WinhancedDb.readGames);
    final games = (await source.loadGames()).valueOrNull!;
    expect(games.map((g) => g.title), ['Portal 2']);
    expect(await source.countByStore(), {Store.steam: 1});
  });

  test('missing database is a clean failure, not a crash', () async {
    final r = await WinhancedLibrarySource(dbPath: '/nope/library.db').loadGames();
    expect(r.isOk, isFalse);
  });
}
