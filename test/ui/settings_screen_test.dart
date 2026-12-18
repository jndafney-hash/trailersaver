import 'dart:io';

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

    // Sections start closed; open the ones checked below.
    for (final title in [
      'Library',
      'Systems',
      'Favorites',
      'Offline mode',
      'Appearance',
      'Screens',
    ]) {
      final header = find.text(title).first;
      await tester.ensureVisible(header);
      await tester.tap(header);
      await tester.pumpAndSettle();
    }

    expect(find.text('Using your Winhanced library'), findsOneWidget);
    expect(find.text('Steam  (1838)'), findsOneWidget);
    expect(find.text('PlayStation (PS5)  (342)'), findsOneWidget);
    expect(find.text('Favorites only'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Blue'));
    await tester.tap(find.byTooltip('Blue'));
    await tester.pump();
    expect(changed?.accentColor, 'blue');

    await tester.ensureVisible(find.text('Light'));
    await tester.tap(find.text('Light'));
    await tester.pump();
    expect(changed?.appearanceMode, 'light');

    expect(find.text('Update available (build 9)'), findsOneWidget);
    expect(find.text('No trailers saved on this PC'), findsOneWidget);
    await tester.ensureVisible(find.text('All games'));
    await tester.tap(find.text('All games'));
    await tester.pump();
    expect(offline?.offlineMode, 'all');
    expect(find.text('Storage limit'), findsOneWidget);

    expect(find.text('Monitor 1 (main) · 2560 × 1440'), findsOneWidget);
    await tester.ensureVisible(find.text('Monitor 2 · 1920 × 1080'));
    await tester.tap(find.text('Monitor 2 · 1920 × 1080'));
    await tester.pump();
    expect(screens?.monitors, ['D1', 'D2']);
    expect(tester.takeException(), isNull);
  });
}
