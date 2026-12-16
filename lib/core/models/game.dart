import 'install_state.dart';
import 'launch_target.dart';
import 'store.dart';
import 'trailer.dart';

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

  const Game({
    required this.sourceId,
    required this.id,
    required this.title,
    required this.store,
    required this.launch,
    this.trailers = const [],
    this.installState = InstallState.unknown,
  });

  String get key => '$sourceId:$id';

  Game withTrailers(List<Trailer> trailers) => Game(
        sourceId: sourceId,
        id: id,
        title: title,
        store: store,
        launch: launch,
        trailers: trailers,
        installState: installState,
      );

  bool get isNotInstalled => installState == InstallState.notInstalled;

  @override
  String toString() => 'Game($key, $title)';
}
