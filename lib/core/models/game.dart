import 'install_state.dart';
import 'launch_target.dart';
import 'store.dart';
import 'trailer.dart';

/// What pressing Enter / Ⓐ does for a game (also drives the on-screen hint).
enum LaunchAction {
  play,

  /// Opens the store's install screen (e.g. Steam's install dialog).
  install,

  /// Opens Winhanced, for games only it can install or start (uninstalled
  /// Epic/GOG/Amazon games, PS5 Remote Play).
  openInWinhanced,
}

class Game {
  /// The [LibrarySource.id] that produced this game.
  final String sourceId;

  /// Id within the store (Steam appid, Playnite GameId, ROM path, ...).
  final String id;
  final String title;
  final Store store;
  final LaunchTarget launch;

  /// Trailers the source already knows about (e.g. ES-DE local videos).
  /// Empty means "ask a TrailerProvider".
  final List<Trailer> trailers;

  final InstallState installState;

  final LaunchAction action;

  /// The console/platform when known (e.g. "SNES" for an emulated game).
  final String? platform;

  /// Tried if [launch] fails (e.g. a store's own launcher isn't installed).
  final LaunchTarget? fallbackLaunch;

  const Game({
    required this.sourceId,
    required this.id,
    required this.title,
    required this.store,
    required this.launch,
    this.trailers = const [],
    this.installState = InstallState.unknown,
    this.action = LaunchAction.play,
    this.fallbackLaunch,
    this.platform,
  });

  /// Stable across sources (Winhanced or Steam API both give 'steam:620'),
  /// so favourites survive a fallback.
  String get key => '${store.name}:$id';

  Game withTrailers(List<Trailer> trailers) => Game(
        sourceId: sourceId,
        id: id,
        title: title,
        store: store,
        launch: launch,
        trailers: trailers,
        installState: installState,
        action: action,
        fallbackLaunch: fallbackLaunch,
        platform: platform,
      );

  /// Where the game is from, shown under its title: the console for
  /// emulated games, else the store ("Steam", "Epic Games", "PS5"...).
  String get systemLabel {
    final p = platform?.trim();
    if (store == Store.emulated && p != null && p.isNotEmpty && p.toLowerCase() != 'pc') {
      return p;
    }
    return store == Store.playstation ? 'PS5' : store.label;
  }

  bool get isNotInstalled => installState == InstallState.notInstalled;

  @override
  String toString() => 'Game($key, $title)';
}
