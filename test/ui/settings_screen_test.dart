import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/core/result.dart';
import 'package:trailersaver/platform/monitors.dart';
import 'package:trailersaver/services/favorites_store.dart';
import 'package:trailersaver/services/offline_store.dart';
import 'package:trailersaver/services/offline_sync.dart';
import 'package:trailersaver/services/settings_store.dart';
import 'package:trailersaver/services/updates.dart';
import 'package:trailersaver/ui/app_theme.dart';
import 'package:trailersaver/ui/settings/settings_screen.dart';

import '../helpers.dart';

void main() {
  testWidgets('settings screen draws, and picking a colour reports it', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Settings? changed;
    Settings? offline;
    Settings? screens;
    final favorites = FavoritesStore();
    final store = OfflineStore(
      Directory.systemTemp.createTempSync('settings_test'),
      MockClient((_) async => http.Response('', 404)),
    );
    final updates = Updates(
      fetcher: fakeFetcher((_) async => json200('{"build": 9, "zip": "x.zip", "notes": "New"}')),
      currentBuild: 1,
      installer: (_, _, _) async => const Ok(null),
    );
    await tester.runAsync(updates.check);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AccentColor.orange, Brightness.dark),
        home: SettingsScreen(
          initial: const Settings(),
          onStart: (_) {},
          onClearCache: () async {},
          onSave: (_) async {},
          winhancedFound: true,
          storeCounts: () async => {Store.steam: 1838, Store.playstation: 342},
          favorites: favorites,
          onAppearanceChanged: (s) async => changed = s,
          offlineSync: OfflineSync(
            store,
            favorites,
            FavoritesStore(prefsKey: FavoritesStore.hiddenKey),
          ),
          onOfflineChanged: (s) async => offline = s,
          onDownloadNow: (_) async {},
          updates: updates,
          onInstallUpdate: () async {},
          onScreensChanged: (s) async => screens = s,
          listMonitors: () async => const [
            Monitor(id: 'D1', primary: true, bounds: Rect.fromLTWH(0, 0, 2560, 1440)),
            Monitor(id: 'D2', primary: false, bounds: Rect.fromLTWH(2560, 0, 1920, 1080)),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> open(String category) async {
      await tester.tap(find.text(category));
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    expect(find.text('Update available (build 9)'), findsOneWidget);

    await open('Library');
    expect(find.text('Using your Winhanced library'), findsOneWidget);
    await back();
    expect(find.text('Using your Winhanced library'), findsNothing);

    await open('Systems');
    expect(find.text('Steam  (1838)'), findsOneWidget);
    expect(find.text('PlayStation (PS5)  (342)'), findsOneWidget);
    await tester.tap(find.text('Steam  (1838)'));
    await tester.pumpAndSettle();
    await back();
    expect(find.text('2 switched off'), findsOneWidget, reason: 'PlayStation is off by default');

    await open('Favorites');
    expect(find.text('Favorites only'), findsOneWidget);
    await back();

    await open('Appearance');
    await tester.tap(find.byTooltip('Blue'));
    await tester.pump();
    expect(changed?.accentColor, 'blue');
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(changed?.appearanceMode, 'light');
    await back();

    await open('Offline mode');
    expect(find.text('No trailers saved on this PC'), findsOneWidget);
    await tester.tap(find.text('All games'));
    await tester.pumpAndSettle();
    expect(offline?.offlineMode, 'all');
    expect(find.text('Storage limit'), findsOneWidget, reason: 'the open page redraws');
    await back();

    await open('Screens');
    expect(find.text('Monitor 1 (main) · 2560 × 1440'), findsOneWidget);
    await tester.tap(find.text('Monitor 2 · 1920 × 1080'));
    await tester.pump();
    expect(screens?.monitors, ['D1', 'D2']);
    await back();

    // Keyboard / controller only: down to "Offline mode", open it, and the
    // first thing focused there is "See all trailers".
    bool focused(Finder f) => Focus.of(tester.element(f)).hasPrimaryFocus;
    for (var i = 0; i < 20 && !focused(find.text('Offline mode')); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(focused(find.text('Offline mode')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(focused(find.text('See all trailers')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('All trailers'), findsOneWidget);
    expect(find.text('Search games'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
