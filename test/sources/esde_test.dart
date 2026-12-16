import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/core/models/launch_target.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/services/launch_uris.dart';
import 'package:trailersaver/sources/esde/esde_command.dart';
import 'package:trailersaver/sources/esde/esde_config.dart';
import 'package:trailersaver/sources/esde/esde_library_source.dart';

void main() {
  final systems = parseSystems(File('assets/esde/es_systems.xml').readAsStringSync());
  final rules = parseFindRules(File('assets/esde/es_find_rules.xml').readAsStringSync());

  EsdeLaunchContext ctx(String rom, {Set<String>? installed, Map<String, String>? files}) =>
      EsdeLaunchContext(
        romPath: rom,
        romRoot: '/storage/emulated/0/ROMs',
        findRules: rules,
        isInstalled: (p) => installed == null || installed.contains(p),
        readFile: (p) => files?[p],
      );

  test('bundled ES-DE files parse', () {
    expect(systems.length, greaterThan(100));
    expect(systems['snes']!.extensions, contains('.sfc'));
    expect(rules['RETROARCH'], isNotEmpty);
  });

  test('RetroArch command becomes an intent with core and ROM extras', () {
    final cmd = systems['snes']!.commands.first.$2;
    final r = buildIntent(cmd, ctx('/storage/emulated/0/ROMs/snes/My Game.sfc'));
    expect(r, isA<IntentLaunch>());
    final i = r as IntentLaunch;
    expect(i.component, startsWith('com.retroarch'));
    final map = i.toMap();
    final extras = map['extras'] as Map;
    expect((extras['ROM'] as Map)['value'], {
      'kind': 'text',
      'value': '/storage/emulated/0/ROMs/snes/My Game.sfc',
    });
    expect(((extras['LIBRETRO'] as Map)['value'] as Map)['value'], contains('/cores/'));
  });

  test('Cemu uses a storage-access link, Eden a file link', () {
    final cemu = systems['wiiu']!.commandFor('Cemu (Standalone)')!;
    final c = buildIntent(cemu, ctx('/storage/emulated/0/ROMs/wiiu/Game.wua')) as IntentLaunch;
    expect(c.component, startsWith('info.cemu'));
    expect(c.data!.kind, 'saf');

    final eden = systems['switch']!.commandFor('Eden (Standalone)')!;
    final e = buildIntent(eden, ctx('/storage/emulated/0/ROMs/switch/Game.nsp')) as IntentLaunch;
    expect(e.package, 'dev.eden.eden_emulator');
    expect(e.action, 'android.nfc.action.TECH_DISCOVERED');
    expect(e.data!.kind, 'provider');
  });

  test('missing emulator is reported', () {
    final cmd = systems['snes']!.commands.first.$2;
    final r = buildIntent(cmd, ctx('/x/y.sfc', installed: {}));
    expect(r, isA<EsdeLaunchProblem>());
    expect((r as EsdeLaunchProblem).missingEmulator, isTrue);
  });

  test('custom command with quoted value and INJECT', () {
    final custom = parseSystems('''<systemList><system><name>test</name><fullname>Test</fullname>
      <path>%ROMPATH%/test</path><extension>.bin</extension>
      <command label="X">%EMULATOR_RETROARCH% %ACTION%=android.intent.action.VIEW %EXTRA_title%="Hello World" %EXTRABOOL_fast%=true %EXTRA_args%=%INJECT%=%BASENAME%.txt</command>
      </system></systemList>''');
    final i = buildIntent(
      custom['test']!.commands.first.$2,
      ctx('/r/test/Game.bin', files: {'/r/test/Game.txt': 'abc'}),
    ) as IntentLaunch;
    expect(i.action, 'android.intent.action.VIEW');
    final extras = i.toMap()['extras'] as Map;
    expect(((extras['title'] as Map)['value'] as Map)['value'], 'Hello World');
    expect((extras['fast'] as Map)['value'], true);
    expect(((extras['args'] as Map)['value'] as Map)['value'], 'abc');
  });

  test('gamelist: names, hidden and alternative emulator', () {
    final g = Gamelist.parse('''<gameList>
      <alternativeEmulator><label>Snes9x</label></alternativeEmulator>
      <game><path>./A.sfc</path><name>Alpha</name></game>
      <game><path>./sub/B.sfc</path><hidden>true</hidden><altemulator>bsnes</altemulator></game>
    </gameList>''');
    expect(g.alternativeEmulator, 'Snes9x');
    expect(g.byPath['A.sfc']!.name, 'Alpha');
    expect(g.byPath['sub/B.sfc']!.hidden, isTrue);
    expect(g.byPath['sub/B.sfc']!.altEmulator, 'bsnes');
  });

  test('scan finds games with videos and DroidDeck files', () {
    final tmp = Directory.systemTemp.createTempSync('esde');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final root = tmp.path;
    File('$root/ROMs/snes/Alpha.sfc').createSync(recursive: true);
    File('$root/ROMs/snes/NoVideo.sfc').createSync(recursive: true);
    File('$root/ROMs/snes/Hidden.sfc').createSync(recursive: true);
    File('$root/ES-DE/downloaded_media/snes/videos/Alpha.mp4').createSync(recursive: true);
    File('$root/ES-DE/downloaded_media/snes/videos/Hidden.mp4').createSync(recursive: true);
    File('$root/ES-DE/gamelists/snes/gamelist.xml')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '<gameList><game><path>./Alpha.sfc</path><name>Alpha Quest</name></game>'
        '<game><path>./Hidden.sfc</path><hidden>true</hidden></game></gameList>',
      );
    File('$root/ROMs/steam/Hades.steam')
      ..createSync(recursive: true)
      ..writeAsStringSync('1145360\n');

    final paths = EsdePaths.fromDir('$root/ES-DE', storageRoot: root);
    final found = scanEsde(systems, paths);
    final alpha = found.singleWhere((s) => s.system == 'snes');
    expect(alpha.title, 'Alpha Quest');
    expect(alpha.video, endsWith('Alpha.mp4'));
    final hades = found.singleWhere((s) => s.droidDeckExt != null);
    expect(hades.droidDeckId, '1145360');

    final game = EsdeLibrarySource.gameFor(
      hades,
      systems[hades.system]!,
      rules,
      (p) => p == droidDeckPackage,
      paths.romRoot,
    );
    expect(game.store, Store.steam);
    expect(game.id, '1145360');
    expect((game.launch as IntentLaunch).action, 'com.droiddeck.launcher.LAUNCH_GAME');
  });

  test('DroidDeck launch intent', () {
    final i = LaunchUris.droidDeck('1145360') as IntentLaunch;
    expect(i.action, 'com.droiddeck.launcher.LAUNCH_GAME');
    final extras = i.toMap()['extras'] as Map;
    expect(((extras['app_id'] as Map)['value'] as Map)['value'], '1145360');
    expect(((extras['game_source'] as Map)['value'] as Map)['value'], 'STEAM');
  });
}
