import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trailersaver/services/favorites_store.dart';
import 'package:trailersaver/services/offline_store.dart';
import 'package:trailersaver/services/offline_sync.dart';
import 'package:trailersaver/ui/settings/offline_screen.dart';

void main() {
  testWidgets('offline screen groups by platform; checked games can be hidden or deleted', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final support = Directory.systemTemp.createTempSync('offline_screen_test');
    final root = Directory('${support.path}${Platform.pathSeparator}offline_trailers')
      ..createSync();
    final folder = Directory('${root.path}${Platform.pathSeparator}steam_1')..createSync();
    File('${folder.path}${Platform.pathSeparator}t.mp4').writeAsStringSync('x');
    File('${root.path}${Platform.pathSeparator}index.json').writeAsStringSync(
      jsonEncode([
        {
          'key': 'steam:1',
          'title': 'Portal',
          'system': 'Steam',
          'folder': 'steam_1',
          'entry': 't.mp4',
          'trailerUrl': 'https://x/t.mp4',
          'bytes': 1,
          'savedAt': '2026-12-01T00:00:00.000',
        },
      ]),
    );
    late OfflineSync sync;
    await tester.runAsync(() async {
      final store = await OfflineStore.open(
        support,
        MockClient((_) async => http.Response('', 404)),
      );
      final hidden = FavoritesStore(prefsKey: FavoritesStore.hiddenKey);
      await hidden.load();
      sync = OfflineSync(store, FavoritesStore(), hidden);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: OfflineScreen(sync: sync, onDownloadNow: () {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Steam'), findsOneWidget);
    expect(find.text('Portal'), findsNothing); // platform closed

    await tester.tap(find.text('Steam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Portal'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Delete trailer'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Don\'t play'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(sync.hidden.contains('steam:1'), isTrue);
    expect(sync.store.has('steam:1'), isTrue); // hiding doesn't delete

    await tester.enterText(find.byType(TextField), 'zelda');
    await tester.pumpAndSettle();
    expect(find.text('Steam'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
