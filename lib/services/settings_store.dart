import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/store.dart';

/// Which games' trailers play (Settings, or D-pad up/down while playing).
enum ShowGames {
  all('Mix', 'Installed and not installed games'),
  installed('Installed', 'Only installed games: Ⓐ starts playing'),
  notInstalled('Not installed', 'Your backlog: Ⓐ opens the install page');

  final String label;
  final String hint;
  const ShowGames(this.label, this.hint);

  static ShowGames byName(String? name) =>
      values.where((v) => v.name == name).firstOrNull ?? ShowGames.all;
}

class Settings {
  final String steamApiKey;
  final String steamId;
  final bool soundOn;

  /// 0–100, used when [soundOn].
  final double volume;

  /// Windows idle time before the screensaver starts.
  final int screensaverMinutes;

  /// Show games that aren't installed too (marked with a tag).
  final bool discoveryMode;

  /// Stores switched off under "Systems". Stores not listed are on, so new
  /// ones appear by default. PlayStation starts off (PS5 games can't start
  /// from the PC; Ⓐ only opens Winhanced).
  final Set<Store> disabledStores;

  static const defaultDisabledStores = {Store.playstation};

  /// Play only games starred as favorites.
  final bool favoritesOnly;

  /// Appearance: [AccentColor] and [AppearanceMode] names (see ui/app_theme.dart).
  final String accentColor;
  final String appearanceMode;

  /// Offline mode: which trailers to keep on this PC ([OfflineMode] name:
  /// off, favorites, all), in HD or smaller, up to [offlineLimitGb]
  /// (0 = no limit).
  final String offlineMode;
  final bool offlineHd;
  final int offlineLimitGb;

  /// Battery saver: 'auto' (when unplugged), 'on' or 'off'. Plays smaller
  /// video, skips decoding muted audio, and pauses downloads and lookups.
  final String batterySaver;

  /// Android: the ES-DE folder, if not found by itself ('' = look for it).
  final String esdePath;

  /// Windows: TrailerSaver's own idle timer (works over Winhanced / Xbox mode).
  final bool idleWatcher;

  /// Monitors to play on ([Monitor.id]s); empty = the main monitor.
  final List<String> monitors;

  /// Fill the whole screen, cropping the edges if the video's shape
  /// differs from the monitor's (instead of black bars).
  final bool fillScreen;

  /// Stop trailers (black screen, monitor may sleep) after this many
  /// minutes. 0 = no limit.
  final int playMinutes;

  /// Which games play: [ShowGames] name. Also switched during trailers
  /// (D-pad up/down).
  final String showGames;

  /// Start each trailer this many seconds in (skips logos and black
  /// openings). 0 = from the start.
  final int skipIntroSeconds;

  const Settings({
    this.steamApiKey = '',
    this.steamId = '',
    this.soundOn = false,
    this.volume = 50,
    this.screensaverMinutes = 5,
    this.playMinutes = 0,
    this.discoveryMode = true,
    this.disabledStores = defaultDisabledStores,
    this.favoritesOnly = false,
    this.accentColor = 'orange',
    this.appearanceMode = 'dark',
    this.offlineMode = 'off',
    this.offlineHd = true,
    this.offlineLimitGb = 10,
    this.monitors = const [],
    this.fillScreen = true,
    this.batterySaver = 'auto',
    this.esdePath = '',
    this.idleWatcher = false,
    this.showGames = 'all',
    this.skipIntroSeconds = 5,
  });

  /// Steam Web API details entered (only needed when Winhanced isn't used).
  bool get hasSteamAccount => steamApiKey.trim().isNotEmpty && steamId.trim().isNotEmpty;

  Settings copyWith({
    String? steamApiKey,
    String? steamId,
    bool? soundOn,
    double? volume,
    int? screensaverMinutes,
    int? playMinutes,
    bool? discoveryMode,
    Set<Store>? disabledStores,
    bool? favoritesOnly,
    String? accentColor,
    String? appearanceMode,
    String? offlineMode,
    bool? offlineHd,
    int? offlineLimitGb,
    List<String>? monitors,
    bool? fillScreen,
    String? batterySaver,
    String? esdePath,
    bool? idleWatcher,
    String? showGames,
    int? skipIntroSeconds,
  }) => Settings(
    steamApiKey: steamApiKey ?? this.steamApiKey,
    steamId: steamId ?? this.steamId,
    soundOn: soundOn ?? this.soundOn,
    volume: volume ?? this.volume,
    screensaverMinutes: screensaverMinutes ?? this.screensaverMinutes,
    playMinutes: playMinutes ?? this.playMinutes,
    discoveryMode: discoveryMode ?? this.discoveryMode,
    disabledStores: disabledStores ?? this.disabledStores,
    favoritesOnly: favoritesOnly ?? this.favoritesOnly,
    accentColor: accentColor ?? this.accentColor,
    appearanceMode: appearanceMode ?? this.appearanceMode,
    offlineMode: offlineMode ?? this.offlineMode,
    offlineHd: offlineHd ?? this.offlineHd,
    offlineLimitGb: offlineLimitGb ?? this.offlineLimitGb,
    monitors: monitors ?? this.monitors,
    fillScreen: fillScreen ?? this.fillScreen,
    batterySaver: batterySaver ?? this.batterySaver,
    esdePath: esdePath ?? this.esdePath,
    idleWatcher: idleWatcher ?? this.idleWatcher,
    showGames: showGames ?? this.showGames,
    skipIntroSeconds: skipIntroSeconds ?? this.skipIntroSeconds,
  );
}

/// Stores settings on this computer only (Windows: the app's AppData folder).
class SettingsStore {
  static const _apiKey = 'steam.apiKey';
  static const _steamId = 'steam.id';
  static const _soundOn = 'player.soundOn';
  static const _volume = 'player.volume';
  static const _screensaverMinutes = 'screensaver.minutes';
  static const _playMinutes = 'player.playMinutes';
  static const _discoveryMode = 'library.discoveryMode';
  static const _disabledStores = 'library.disabledStores';
  static const _favoritesOnly = 'library.favoritesOnly';
  static const _accentColor = 'appearance.accent';
  static const _appearanceMode = 'appearance.mode';
  static const _offlineMode = 'offline.mode';
  static const _offlineHd = 'offline.hd';
  static const _offlineLimitGb = 'offline.limitGb';
  static const _monitors = 'player.monitors';
  static const _fillScreen = 'player.fillScreen';
  static const _batterySaver = 'power.batterySaver';
  static const _esdePath = 'esde.path';
  static const _idleWatcher = 'screensaver.idleWatcher';
  static const _showGames = 'library.showGames';
  static const _skipIntro = 'player.skipIntroSeconds';

  Future<Settings> load() async {
    final p = await SharedPreferences.getInstance();
    await p.reload(); // another copy (idle timer, screensaver) may have saved
    return Settings(
      steamApiKey: p.getString(_apiKey) ?? '',
      steamId: p.getString(_steamId) ?? '',
      soundOn: p.getBool(_soundOn) ?? false,
      volume: p.getDouble(_volume) ?? 50,
      screensaverMinutes: p.getInt(_screensaverMinutes) ?? 5,
      playMinutes: p.getInt(_playMinutes) ?? 0,
      discoveryMode: p.getBool(_discoveryMode) ?? true,
      disabledStores:
          p.getStringList(_disabledStores)?.map(Store.byName).nonNulls.toSet() ??
          Settings.defaultDisabledStores,
      favoritesOnly: p.getBool(_favoritesOnly) ?? false,
      accentColor: p.getString(_accentColor) ?? 'orange',
      appearanceMode: p.getString(_appearanceMode) ?? 'dark',
      offlineMode: p.getString(_offlineMode) ?? 'off',
      offlineHd: p.getBool(_offlineHd) ?? true,
      offlineLimitGb: p.getInt(_offlineLimitGb) ?? 10,
      monitors: p.getStringList(_monitors) ?? const [],
      fillScreen: p.getBool(_fillScreen) ?? true,
      batterySaver: p.getString(_batterySaver) ?? 'auto',
      esdePath: p.getString(_esdePath) ?? '',
      idleWatcher: p.getBool(_idleWatcher) ?? false,
      // Before this setting, Discovery Mode off meant "installed only".
      showGames:
          p.getString(_showGames) ??
          ((p.getBool(_discoveryMode) ?? true) ? ShowGames.all.name : ShowGames.installed.name),
      skipIntroSeconds: p.getInt(_skipIntro) ?? 5,
    );
  }

  Future<void> save(Settings s) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_apiKey, s.steamApiKey.trim());
    await p.setString(_steamId, s.steamId.trim());
    await p.setBool(_soundOn, s.soundOn);
    await p.setDouble(_volume, s.volume);
    await p.setInt(_screensaverMinutes, s.screensaverMinutes);
    await p.setInt(_playMinutes, s.playMinutes);
    await p.setBool(_discoveryMode, s.discoveryMode);
    await p.setStringList(_disabledStores, [for (final st in s.disabledStores) st.name]);
    await p.setBool(_favoritesOnly, s.favoritesOnly);
    await p.setString(_accentColor, s.accentColor);
    await p.setString(_appearanceMode, s.appearanceMode);
    await p.setString(_offlineMode, s.offlineMode);
    await p.setBool(_offlineHd, s.offlineHd);
    await p.setInt(_offlineLimitGb, s.offlineLimitGb);
    await p.setStringList(_monitors, s.monitors);
    await p.setBool(_fillScreen, s.fillScreen);
    await p.setString(_batterySaver, s.batterySaver);
    await p.setString(_esdePath, s.esdePath.trim());
    await p.setBool(_idleWatcher, s.idleWatcher);
    await p.setString(_showGames, s.showGames);
    await p.setInt(_skipIntro, s.skipIntroSeconds);
  }
}
