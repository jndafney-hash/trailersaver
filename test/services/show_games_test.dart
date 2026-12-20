import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trailersaver/services/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Discovery Mode off becomes "Installed"; new settings are kept', () async {
    SharedPreferences.setMockInitialValues({'library.discoveryMode': false});
    final store = SettingsStore();
    var s = await store.load();
    expect(ShowGames.byName(s.showGames), ShowGames.installed);
    expect(s.skipIntroSeconds, 5);

    await store.save(s.copyWith(showGames: ShowGames.notInstalled.name, skipIntroSeconds: 0));
    s = await store.load();
    expect(ShowGames.byName(s.showGames), ShowGames.notInstalled);
    expect(s.skipIntroSeconds, 0);
  });

  test('unknown names fall back to Mix', () {
    expect(ShowGames.byName('nonsense'), ShowGames.all);
  });
}
