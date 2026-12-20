import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/core/models/install_state.dart';
import 'package:trailersaver/core/models/launch_target.dart';
import 'package:trailersaver/sources/steam/steam_library_source.dart';
import 'package:trailersaver/sources/steam/steam_local_library.dart';
import 'package:trailersaver/sources/steam/vdf.dart';

import '../helpers.dart';

const libraryFoldersNew = r'''
"libraryfolders"
{
	"0"
	{
		"path"		"C:\\Program Files (x86)\\Steam"
		"label"		""
		"apps"
		{
			"620"		"12345"
		}
	}
	"1"
	{
		"path"		"D:\\SteamLibrary"
	}
}
''';

const libraryFoldersOld = r'''
"LibraryFolders"
{
	"TimeNextStatsReport"		"1234"
	"1"		"E:\\Games\\Steam"
}
''';

String acf(String id, int flags) =>
    '''
"AppState"
{
	"appid"		"$id"
	"name"		"Game $id"
	"StateFlags"		"$flags"
	"installdir"		"Game$id"
}
''';

void main() {
  test('vdf parser handles nesting, escapes and comments', () {
    final v = Vdf.parse('// comment\n"a" { "b" "x\\\\y" "c" { "d" "1" } }');
    expect(v, {
      'a': {
        'b': r'x\y',
        'c': {'d': '1'},
      },
    });
  });

  test('libraryfolders.vdf, new and old formats', () {
    expect(SteamLocalLibrary.parseLibraryFolders(libraryFoldersNew), [
      r'C:\Program Files (x86)\Steam',
      r'D:\SteamLibrary',
    ]);
    expect(SteamLocalLibrary.parseLibraryFolders(libraryFoldersOld), [r'E:\Games\Steam']);
  });

  test('StateFlags bit 4 means installed', () {
    expect(SteamLocalLibrary.isFullyInstalled(acf('1', 4)), isTrue);
    expect(SteamLocalLibrary.isFullyInstalled(acf('1', 6)), isTrue);
    expect(SteamLocalLibrary.isFullyInstalled(acf('1', 1026)), isFalse);
    expect(SteamLocalLibrary.isFullyInstalled('garbage'), isFalse);
  });

  test('scans every library folder for installed manifests', () async {
    final root = await Directory.systemTemp.createTemp('steam');
    final second = await Directory.systemTemp.createTemp('steamlib');
    final sep = Platform.pathSeparator;
    await Directory('${root.path}${sep}steamapps').create();
    await Directory('${second.path}${sep}steamapps').create();
    File('${root.path}${sep}steamapps${sep}libraryfolders.vdf').writeAsStringSync(
      '"libraryfolders" { "0" { "path" "${root.path}" } "1" { "path" "${second.path}" } }',
    );
    File('${root.path}${sep}steamapps${sep}appmanifest_620.acf').writeAsStringSync(acf('620', 4));
    File('${second.path}${sep}steamapps${sep}appmanifest_440.acf').writeAsStringSync(acf('440', 4));
    File('${second.path}${sep}steamapps${sep}appmanifest_570.acf')
        .writeAsStringSync(acf('570', 1026));

    final local = SteamLocalLibrary(findSteamRoot: () async => root.path);
    expect(await local.installedAppIds(), {'620', '440'});
    expect(await SteamLocalLibrary(findSteamRoot: () async => null).installedAppIds(), isNull);
  });

  test('source marks install state and uses steam://install for missing games', () async {
    final source = SteamLibrarySource(
      fetcher: fakeFetcher((_) async => json200(fixture('owned_games.json'))),
      cache: await tempCache('install', FakeClock()),
      apiKey: 'KEY',
      steamIdInput: '76561198000000001',
      local: _FakeLocal({'620'}),
    );
    final games = (await source.loadGames()).valueOrNull!;
    final portal = games.firstWhere((g) => g.id == '620');
    final dota = games.firstWhere((g) => g.id == '570');
    expect(portal.installState, InstallState.installed);
    expect((portal.launch as UriLaunch).uri, 'steam://rungameid/620');
    expect(dota.installState, InstallState.notInstalled);
    expect((dota.launch as UriLaunch).uri, 'steam://install/570');
  });
}

class _FakeLocal extends SteamLocalLibrary {
  final Set<String> ids;
  _FakeLocal(this.ids) : super(findSteamRoot: () async => null);
  @override
  Future<Set<String>?> installedAppIds() async => ids;
}
