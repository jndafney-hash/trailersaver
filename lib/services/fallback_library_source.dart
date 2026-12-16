import '../core/library_source.dart';
import '../core/log.dart';
import '../core/models/game.dart';
import '../core/result.dart';

/// Tries each source in order and uses the first that returns games.
/// E.g. Winhanced first, then the Steam Web API if Winhanced can't be read.
class FallbackLibrarySource implements LibrarySource {
  final List<LibrarySource> sources;

  /// Which source supplied the games last time (for the settings screen).
  String? usedSource;

  FallbackLibrarySource(this.sources);

  @override
  String get id => sources.map((s) => s.id).join('|');

  @override
  String get displayName => sources.map((s) => s.displayName).join(' or ');

  @override
  Future<Result<List<Game>>> loadGames({bool forceRefresh = false}) async {
    final problems = <String>[];
    for (final s in sources) {
      final r = await s.loadGames(forceRefresh: forceRefresh);
      if (r case Ok()) {
        usedSource = s.displayName;
        if (problems.isNotEmpty) log('Using ${s.displayName}; ${problems.join('; ')}');
        return r;
      }
      problems.add('${s.displayName}: ${r.failureOrNull!.message}');
    }
    return Err(Failure(
        FailureKind.notFound,
        problems.isEmpty
            ? 'No game library is set up.'
            : problems.join('\n')));
  }
}
