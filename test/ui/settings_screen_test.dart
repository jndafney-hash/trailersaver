import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trailersaver/core/models/store.dart';
import 'package:trailersaver/services/favorites_store.dart';
import 'package:trailersaver/services/settings_store.dart';
import 'package:trailersaver/ui/app_theme.dart';
import 'package:trailersaver/ui/settings/settings_screen.dart';

void main() {
  testWidgets('settings screen draws, and picking a colour reports it', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Settings? changed;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(AccentColor.orange, Brightness.dark),
      home: SettingsScreen(
        initial: const Settings(),
        onStart: (_) {},
        onClearCache: () async {},
        onSave: (_) async {},
        winhancedFound: true,
        storeCounts: () async => {Store.steam: 1838, Store.playstation: 342},
        favorites: FavoritesStore(),
        onAppearanceChanged: (s) async => changed = s,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Using your Winhanced library'), findsOneWidget);
    expect(find.text('Steam  (1838)'), findsOneWidget);
    expect(find.text('PlayStation (PS5)  (342)'), findsOneWidget);
    expect(find.text('Favorites only'), findsOneWidget);

    await tester.tap(find.byTooltip('Blue'));
    await tester.pump();
    expect(changed?.accentColor, 'blue');

    await tester.tap(find.text('Light'));
    await tester.pump();
    expect(changed?.appearanceMode, 'light');
    expect(tester.takeException(), isNull);
  });
}
