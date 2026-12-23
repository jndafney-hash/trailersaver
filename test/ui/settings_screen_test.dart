import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/core/result.dart';
import 'package:trailersaver/platform/monitors.dart';
import 'package:trailersaver/services/favorites_store.dart';
import 'package:trailersaver/services/menu_input.dart';
import 'package:trailersaver/services/offline_store.dart';
import 'package:trailersaver/services/offline_sync.dart';
import 'package:trailersaver/services/settings_store.dart';
import 'package:trailersaver/services/updates.dart';
import 'package:trailersaver/ui/app_theme.dart';
import 'package:trailersaver/ui/settings/settings_screen.dart';

import '../helpers.dart';

void main() {
  testWidgets('settings work with a controller and by touch, like App Shortcuts', (tester) async {
    // The handheld's screen.
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Settings? changed;
    Settings? offline;
    Settings? screens;
    Settings? started;
    final pad = StreamController<MenuCommand>.broadcast();
    addTearDown(pad.close);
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
          onStart: (s) => started = s,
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
          commands: pad.stream,
          fillScreen: false,
          listMonitors: () async => const [
            Monitor(id: 'D1', primary: true, bounds: Rect.fromLTWH(0, 0, 2560, 1440)),
            Monitor(id: 'D2', primary: false, bounds: Rect.fromLTWH(2560, 0, 1920, 1080)),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> press(MenuCommand c, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        pad.add(c);
        await tester.pump();
        await tester.pumpAndSettle();
      }
    }

    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).first);
      await tester.pumpAndSettle();
    }

    expect(find.text('Play trailers'), findsWidgets);
    expect(find.text('Update available (build 9)'), findsOneWidget);

    // Controller: the home screen is a grid of big tiles. Right twice = Games
    // (after Play and the update), Ⓐ opens it; its first tile is Library.
    await press(MenuCommand.right, 2);
    await press(MenuCommand.activate);
    expect(find.text('Saved trailers'), findsOneWidget);
    await press(MenuCommand.activate);
    expect(find.text('Using your Winhanced library'), findsOneWidget);
    await press(MenuCommand.back);
    expect(find.text('Using your Winhanced library'), findsNothing);
    await press(MenuCommand.back);

    // Down and right all the way: the last tiles are reachable and on screen.
    await press(MenuCommand.down, 10);
    await press(MenuCommand.right, 10);
    expect(find.text('Help & updates').hitTestable(), findsOneWidget);
    await press(MenuCommand.up, 10);
    await press(MenuCommand.left, 10);

    // Touch: Games → Systems.
    await tap('Games');
    await tap('Systems');
    expect(find.text('Steam'), findsOneWidget);
    expect(find.text('1,838 games'), findsOneWidget);
    expect(find.text('342 games · Remote Play'), findsOneWidget);
    await press(MenuCommand.back);

    // Games → Saved trailers (offline settings).
    await tap('Saved trailers');
    expect(find.text('No trailers saved on this PC'), findsOneWidget);
    await tap('Save trailers');
    await tap('All games');
    expect(offline?.offlineMode, 'all');
    expect(find.text('Storage limit'), findsOneWidget);
    await press(MenuCommand.back);

    // Games → the Offline mode switch turns it off, and back on to the same choice.
    await tap('Offline mode');
    expect(offline?.offlineMode, 'off');
    await tap('Offline mode');
    expect(offline?.offlineMode, 'all');

    // Typing with the on-screen keyboard: Ⓐ on "q", then ☰ = Done.
    await tap('Steam account');
    await press(MenuCommand.activate);
    expect(find.text('Shift'), findsOneWidget);
    await press(MenuCommand.activate);
    await press(MenuCommand.start);
    expect(find.text('Shift'), findsNothing);
    await press(MenuCommand.back);
    await press(MenuCommand.back);

    // Look & screens: ▶ on "Accent color" changes it; Ⓐ on "Mode" lists the
    // choices; the monitors are on the same page.
    await tap('Look & screens');
    await press(MenuCommand.down);
    await press(MenuCommand.right);
    expect(changed?.accentColor, AccentColor.values[1].name);
    await press(MenuCommand.up);
    await press(MenuCommand.activate);
    await tap('Light');
    expect(changed?.appearanceMode, 'light');
    expect(find.text('Monitor 1 (main) · 2560 × 1440'), findsOneWidget);
    await tap('Monitor 2 · 1920 × 1080');
    expect(screens?.monitors, ['D1', 'D2']);
    await press(MenuCommand.back);

    // Trailers and Power open.
    await tap('Trailers');
    expect(find.text('Play trailer sound'), findsOneWidget);
    expect(find.text('Fill the screen'), findsOneWidget);
    await press(MenuCommand.back);
    await tap('Power');
    expect(find.text('Stop trailers after'), findsOneWidget);
    await press(MenuCommand.back);

    // ☰ starts the trailers, with what was typed.
    await press(MenuCommand.start);
    expect(started?.steamApiKey, 'q');
    expect(tester.takeException(), isNull);
  });
}
