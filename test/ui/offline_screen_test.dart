import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trailersaver/core/models/game.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/core/models/trailer.dart';
import 'package:trailersaver/services/catalog.dart';
import 'package:trailersaver/services/favorites_store.dart';
import 'package:trailersaver/services/launch_uris.dart';
import 'package:trailersaver/services/offline_store.dart';
import 'package:trailersaver/services/offline_sync.dart';
import 'package:trailersaver/services/settings_store.dart';
import 'package:trailersaver/ui/settings/offline_screen.dart';

PlayableEntry entry(String id, String title) => PlayableEntry(
  Game(sourceId: 's', id: id, title: title, store: Store.steam, launch: LaunchUris.steam(id)),
  [Trailer(url: 'https://cdn/$id.mp4')],
);

void main() {
  testWidgets('search, retry a failed download, select and hide a game', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final sync = OfflineSync(
      OfflineStore(
        Directory.systemTemp.createTempSync('offline_screen_test'),
        MockClient((_) async => http.Response('missing', 404)),
      ),
      FavoritesStore(),
      hidden: GameListStore.hidden(),
      noDownload: GameListStore.noDownload(),
    )..configure(const Settings(offlineMode: 'all'));
    await tester.runAsync(() async {
      sync.offer(entry('1', 'Halo Infinite'));
      sync.offer(entry('2', 'Portal 2'));
      for (var i = 0; i < 100 && sync.busy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    expect(sync.items.where((i) => i.state == OfflineItemState.failed), hasLength(2));

    await tester.pumpWidget(
      MaterialApp(
        home: OfflineScreen(sync: sync, onDownloadNow: () {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Retry failed (2)'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'portal');
    await tester.pumpAndSettle();
    expect(find.text('Portal 2'), findsOneWidget);
    expect(find.text('Halo Infinite'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget, reason: 'per-game retry');

    // Select it: the action bar appears, separate Hide and Retry.
    await tester.tap(find.text('Portal 2'));
    await tester.pumpAndSettle();
    expect(find.text('1 game selected  ·  Ⓨ or Delete key for actions'), findsOneWidget);
    expect(find.text('Delete trailer'), findsNothing, reason: 'nothing saved to delete');
    await tester.tap(find.text('Hide (never play)'));
    await tester.pumpAndSettle();
    expect(sync.hidden.keys, {'steam:2'});
    expect(find.textContaining('never plays'), findsOneWidget);

    // Ⓨ (the Menu key) on the focused row: its actions, usable by controller.
    await tester.tap(find.text('Portal 2'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('Unhide (play again)'), findsWidgets);
    await tester.tap(find.widgetWithText(ListTile, 'Unhide (play again)'));
    await tester.pumpAndSettle();
    expect(sync.hidden.keys, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
