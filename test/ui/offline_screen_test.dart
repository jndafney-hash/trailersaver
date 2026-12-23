import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trailersaver/services/favorites_store.dart';
import 'package:trailersaver/services/menu_input.dart';
import 'package:trailersaver/services/offline_store.dart';
import 'package:trailersaver/services/offline_sync.dart';
import 'package:trailersaver/ui/settings/offline_screen.dart';
import 'package:trailersaver/ui/shell/menu_shell.dart';

void main() {
  testWidgets('platform tiles → games → choices; tick several; hide, star', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final support = Directory.systemTemp.createTempSync('offline_screen_test');
    final root = Directory('${support.path}${Platform.pathSeparator}offline_trailers')
      ..createSync();
    final index = <Map<String, Object>>[];
    for (final (id, title) in [(1, 'Portal'), (2, 'Celeste'), (3, 'Balatro')]) {
      final folder = Directory('${root.path}${Platform.pathSeparator}steam_$id')..createSync();
      File('${folder.path}${Platform.pathSeparator}t.mp4').writeAsStringSync('x');
      index.add({
        'key': 'steam:$id',
        'title': title,
        'system': 'Steam',
        'folder': 'steam_$id',
        'entry': 't.mp4',
        'trailerUrl': 'https://x/t.mp4',
        'bytes': 1,
        'savedAt': '2026-12-01T00:00:00.000',
      });
    }
    File('${root.path}${Platform.pathSeparator}index.json').writeAsStringSync(jsonEncode(index));
    late OfflineSync sync;
    await tester.runAsync(() async {
      final store = await OfflineStore.open(
        support,
        MockClient((_) async => http.Response('', 404)),
      );
      final hidden = FavoritesStore(prefsKey: FavoritesStore.hiddenKey);
      await hidden.load();
      final favorites = FavoritesStore();
      await favorites.load();
      sync = OfflineSync(store, favorites, hidden);
    });

    final shell = MenuShellController();
    final pad = StreamController<MenuCommand>();
    addTearDown(pad.close);
    shell.push(offlinePage(shell: shell, sync: sync, onDownloadNow: () {}, onDeleteAll: () {}));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MenuShell(controller: shell, commands: pad.stream),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(MenuCommand c) async {
      pad.add(c);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    expect(find.text('3 of 3 saved'), findsOneWidget);
    await tester.tap(find.text('Steam'));
    await tester.pumpAndSettle();
    // A–Z.
    expect(
      tester.getTopLeft(find.text('Balatro')).dy,
      lessThan(tester.getTopLeft(find.text('Portal')).dy),
    );

    // Ⓧ ticks Balatro, down, Ⓧ ticks Celeste, Ⓨ opens the choices.
    await press(MenuCommand.x);
    await press(MenuCommand.down);
    await press(MenuCommand.x);
    expect(find.text('Ticked'), findsNWidgets(2));
    await press(MenuCommand.y);
    expect(find.text('2 games ticked'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Don\'t play'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(sync.hidden.contains('steam:3'), isTrue);
    expect(sync.hidden.contains('steam:2'), isTrue);
    expect(sync.hidden.contains('steam:1'), isFalse);
    expect(sync.store.has('steam:3'), isTrue); // hiding doesn't delete
    expect(find.text('Ticked'), findsNothing);

    // One game: Ⓐ → Star.
    await tester.tap(find.text('Portal'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Star'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(sync.favorites.contains('steam:1'), isTrue);

    // Back on the tiles: the hidden ones have their own tile.
    await press(MenuCommand.back);
    expect(find.text('Hidden'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
