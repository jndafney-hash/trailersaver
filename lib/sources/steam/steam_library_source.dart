import '../../core/cache/json_cache.dart';
import '../../core/library_source.dart';
import '../../core/log.dart';
import '../../core/models/game.dart';
import '../../core/models/install_state.dart';
import '../../core/models/store.dart';
import '../../core/net/http_fetcher.dart';
import '../../core/result.dart';
import '../../services/launch_uris.dart';
import 'steam_id.dart';
import 'steam_local_library.dart';

/// The user's owned Steam games, from the Steam Web API.
class SteamLibrarySource implements LibrarySource {
  static const ownedGamesMaxAge = Duration(hours: 24);

  final HttpFetcher fetcher;
  final JsonCache cache;
  final String apiKey;
  final String steamIdInput;

  /// Reads install state from Steam's files on this PC. Null = unknown.
  final SteamLocalLibrary? local;

  SteamLibrarySource({
    this.local,
    required this.fetcher,
    required this.cache,
    required this.apiKey,
    required this.steamIdInput,
  });

  @override
  String get id => 'steam';

  @override
  String get displayName => 'Steam';

  @override
  Future<Result<List<Game>>> loadGames({bool forceRefresh = false}) async {
    final result = await _loadOwned(forceRefresh);
    if (result case Ok(:final value)) return Ok(await _withInstallState(value));
    return result;
  }

  /// Marks each game installed / not installed. Not-installed games launch
  /// Steam's install dialog instead of trying to run.
  Future<List<Game>> _withInstallState(List<Game> games) async {
    final installed = await local?.installedAppIds();
    if (installed == null) return games;
    return [
      for (final g in games)
        installed.contains(g.id)
            ? _game(g.id, g.title, InstallState.installed)
            : _game(g.id, g.title, InstallState.notInstalled),
    ];
  }

  Future<Result<List<Game>>> _loadOwned(bool forceRefresh) async {
    if (apiKey.trim().isEmpty) {
      return const Err(Failure(FailureKind.invalidInput, 'Enter your Steam Web API key.'));
    }
    final idResult = await resolveSteamId();
    final steamId = idResult.valueOrNull;
    if (steamId == null) return Err(idResult.failureOrNull!);

    final cacheKey = 'owned:$steamId';
    if (!forceRefresh) {
      final fresh = cache.get(cacheKey, ownedGamesMaxAge);
      if (fresh != null) return Ok(_gamesFromCache(fresh));
    }

    final uri = Uri.https('api.steampowered.com', '/IPlayerService/GetOwnedGames/v1/', {
      'key': apiKey.trim(),
      'steamid': steamId,
      'include_appinfo': '1',
      'include_played_free_games': '1',
      'format': 'json',
    });
    final response = await fetcher.getJson(uri);
    final Result<List<Game>> parsed = switch (response) {
      Ok(:final value) => parseOwnedGames(value),
      Err(:final failure) => Err(_explain(failure)),
    };

    if (parsed case Ok(:final value)) {
      cache.put(cacheKey, [
        for (final g in value) {'appid': g.id, 'name': g.title},
      ]);
      return parsed;
    }
    // Network trouble: fall back to the last list we had, however old.
    final stale = cache.getStale(cacheKey);
    if (stale != null) {
      log('Using cached Steam library: ${parsed.failureOrNull}');
      return Ok(_gamesFromCache(stale));
    }
    return parsed;
  }

  /// Turns the user's input into a SteamID64, resolving custom URL names.
  Future<Result<String>> resolveSteamId() async {
    final input = SteamIdInput.parse(steamIdInput);
    switch (input) {
      case null:
        return const Err(Failure(FailureKind.invalidInput, 'Enter your Steam ID or profile URL.'));
      case SteamId64(:final value):
        return Ok(value);
      case VanityName(:final value):
        final cacheKey = 'vanity:${value.toLowerCase()}';
        final cached = cache.getStale(cacheKey);
        if (cached is String) return Ok(cached);
        final uri = Uri.https('api.steampowered.com', '/ISteamUser/ResolveVanityURL/v1/', {
          'key': apiKey.trim(),
          'vanityurl': value,
        });
        final response = await fetcher.getJson(uri);
        if (response case Err(:final failure)) return Err(_explain(failure));
        final body = (response.valueOrNull as Map?)?['response'];
        if (body is Map && body['success'] == 1 && body['steamid'] is String) {
          cache.put(cacheKey, body['steamid']);
          return Ok(body['steamid'] as String);
        }
        return Err(
          Failure(
            FailureKind.invalidInput,
            'No Steam profile found for "$value". Try your 17-digit SteamID64.',
          ),
        );
    }
  }

  /// Parses a GetOwnedGames response.
  static Result<List<Game>> parseOwnedGames(Object? json) {
    final response = json is Map ? json['response'] : null;
    if (response is! Map) {
      return const Err(Failure(FailureKind.badResponse, 'Unexpected reply from Steam.'));
    }
    final games = response['games'];
    if (games is! List || games.isEmpty) {
      return const Err(
        Failure(
          FailureKind.notFound,
          'Steam returned no games. Check the Steam ID, and that your profile\'s '
          '"Game details" privacy setting is Public.',
        ),
      );
    }
    final result = <Game>[];
    for (final g in games) {
      if (g is! Map || g['appid'] == null) continue;
      result.add(_game('${g['appid']}', (g['name'] as String?) ?? 'App ${g['appid']}'));
    }
    return Ok(result);
  }

  static Game _game(String appId, String name, [InstallState state = InstallState.unknown]) => Game(
    sourceId: 'steam',
    id: appId,
    title: name,
    store: Store.steam,
    launch: state == InstallState.notInstalled
        ? LaunchUris.steamInstall(appId)
        : LaunchUris.steam(appId),
    installState: state,
    action: state == InstallState.notInstalled ? LaunchAction.install : LaunchAction.play,
  );

  List<Game> _gamesFromCache(Object cached) => [
    for (final g in cached as List) _game('${(g as Map)['appid']}', g['name'] as String),
  ];

  Failure _explain(Failure f) => switch (f.kind) {
    FailureKind.unauthorized => const Failure(
      FailureKind.unauthorized,
      'Steam rejected the API key. Check it at steamcommunity.com/dev/apikey.',
    ),
    FailureKind.network => Failure(
      FailureKind.network,
      'Could not reach Steam (${f.message}). Check your internet connection.',
    ),
    _ => f,
  };
}
