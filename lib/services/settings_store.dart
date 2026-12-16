import 'package:shared_preferences/shared_preferences.dart';

class Settings {
  final String steamApiKey;
  final String steamId;
  final bool soundOn;

  /// 0–100, used when [soundOn].
  final double volume;

  /// Windows idle time before the screensaver starts.
  final int screensaverMinutes;

  /// Stop trailers (black screen, monitor may sleep) after this many
  /// minutes. 0 = no limit.
  final int playMinutes;

  const Settings({
    this.steamApiKey = '',
    this.steamId = '',
    this.soundOn = false,
    this.volume = 50,
    this.screensaverMinutes = 5,
    this.playMinutes = 0,
  });

  bool get isConfigured => steamApiKey.trim().isNotEmpty && steamId.trim().isNotEmpty;

  Settings copyWith(
          {String? steamApiKey,
          String? steamId,
          bool? soundOn,
          double? volume,
          int? screensaverMinutes,
          int? playMinutes}) =>
      Settings(
        steamApiKey: steamApiKey ?? this.steamApiKey,
        steamId: steamId ?? this.steamId,
        soundOn: soundOn ?? this.soundOn,
        volume: volume ?? this.volume,
        screensaverMinutes: screensaverMinutes ?? this.screensaverMinutes,
        playMinutes: playMinutes ?? this.playMinutes,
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

  Future<Settings> load() async {
    final p = await SharedPreferences.getInstance();
    return Settings(
      steamApiKey: p.getString(_apiKey) ?? '',
      steamId: p.getString(_steamId) ?? '',
      soundOn: p.getBool(_soundOn) ?? false,
      volume: p.getDouble(_volume) ?? 50,
      screensaverMinutes: p.getInt(_screensaverMinutes) ?? 5,
      playMinutes: p.getInt(_playMinutes) ?? 0,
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
  }
}
