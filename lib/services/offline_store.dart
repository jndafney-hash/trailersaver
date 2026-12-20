import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/log.dart';
import '../core/models/game.dart';
import '../core/models/trailer.dart';
import 'downloader.dart';
import 'hls.dart';

/// One game's trailer saved on this PC.
class SavedTrailer {
  final String key; // Game.key
  final String title;
  final String system;
  final String folder; // under OfflineStore.root
  final String entry; // file to play, inside folder
  final String? audio; // separate sound file, inside folder (saved HLS)
  final String trailerUrl; // Trailer.url it was saved from
  final int bytes;
  final DateTime savedAt;

  const SavedTrailer({
    required this.key,
    required this.title,
    required this.system,
    required this.folder,
    required this.entry,
    this.audio,
    required this.trailerUrl,
    required this.bytes,
    required this.savedAt,
  });

  SavedTrailer withFiles(String entry, String? audio, int bytes) => SavedTrailer(
    key: key,
    title: title,
    system: system,
    folder: folder,
    entry: entry,
    audio: audio,
    trailerUrl: trailerUrl,
    bytes: bytes,
    savedAt: savedAt,
  );

  Map<String, Object> toJson() => {
    'key': key,
    'title': title,
    'system': system,
    'folder': folder,
    'entry': entry,
    'audio': ?audio,
    'url': trailerUrl,
    'bytes': bytes,
    'savedAt': savedAt.toIso8601String(),
  };

  static SavedTrailer? fromJson(Object? j) {
    if (j is! Map || j['key'] is! String || j['folder'] is! String || j['entry'] is! String) {
      return null;
    }
    return SavedTrailer(
      key: j['key'] as String,
      title: '${j['title'] ?? ''}',
      system: '${j['system'] ?? ''}',
      folder: j['folder'] as String,
      entry: j['entry'] as String,
      audio: j['audio'] is String ? j['audio'] as String : null,
      trailerUrl: '${j['url'] ?? ''}',
      bytes: (j['bytes'] as num?)?.toInt() ?? 0,
      savedAt: DateTime.tryParse('${j['savedAt']}') ?? DateTime(2026),
    );
  }

  Trailer get asTrailer => Trailer(url: trailerUrl, title: title);
}

enum SaveOutcome { saved, full, unsupported, failed, cancelled }

/// Trailers kept on disk so TrailerSaver works without internet. One
/// trailer per game, each in its own folder, listed in `index.json`.
class OfflineStore extends ChangeNotifier {
  final Directory root;
  final http.Client _client;
  final Map<String, SavedTrailer> _index = {};

  OfflineStore(this.root, this._client);

  /// False for extra monitor copies: they read the main copy's saves but
  /// never change them on disk.
  bool _mayChange = true;

  /// [cleanup]: remove leftovers of interrupted downloads. Off for extra
  /// monitor copies, which must not touch the main copy's downloads.
  static Future<OfflineStore> open(
    Directory supportDir,
    http.Client client, {
    bool cleanup = true,
  }) async {
    final store = OfflineStore(
      Directory('${supportDir.path}${Platform.pathSeparator}offline_trailers'),
      client,
    );
    store._mayChange = cleanup;
    await store._load(cleanup: cleanup);
    return store;
  }

  File get _indexFile => File(_join(root.path, 'index.json'));

  int get count => _index.length;
  int get totalBytes => _index.values.fold(0, (sum, t) => sum + t.bytes);
  List<SavedTrailer> get items =>
      _index.values.toList()..sort((a, b) => b.savedAt.compareTo(a.savedAt));
  bool has(String gameKey) => _index.containsKey(gameKey);
  SavedTrailer? operator [](String gameKey) => _index[gameKey];

  /// Full path of the file to play for [gameKey], if saved.
  String? pathFor(String gameKey) {
    final t = _index[gameKey];
    return t == null ? null : _join(root.path, t.folder, t.entry);
  }

  /// Full path of [gameKey]'s separate sound file, if it has one.
  String? audioPathFor(String gameKey) {
    final t = _index[gameKey];
    final a = t?.audio;
    return t == null || a == null ? null : _join(root.path, t.folder, a);
  }

  /// Trailers the user deleted one by one: not downloaded again until
  /// they say so. Kept next to the trailers folder (a full wipe clears it
  /// too, see [wipe]).
  final Set<String> _deleted = {};
  File get _deletedFile => File(_join(root.parent.path, 'offline_deleted.json'));

  bool isDeleted(String gameKey) => _deleted.contains(gameKey);

  /// Deletes these games' saved trailers and keeps them from downloading
  /// again.
  Future<void> deleteGames(Set<String> gameKeys) async {
    _deleted.addAll(gameKeys);
    await _saveDeleted();
    await removeWhere((t) => gameKeys.contains(t.key));
    notifyListeners();
  }

  /// Lets deleted games download again.
  Future<void> allowAgain(Set<String> gameKeys) async {
    _deleted.removeAll(gameKeys);
    await _saveDeleted();
    notifyListeners();
  }

  Future<void> _saveDeleted() async {
    try {
      await _deletedFile.writeAsString(jsonEncode(_deleted.toList()));
    } catch (e) {
      log('Could not save the deleted trailers list', error: e);
    }
  }

  Future<void> _load({bool cleanup = true}) async {
    _index.clear();
    try {
      if (await _deletedFile.exists()) {
        _deleted
          ..clear()
          ..addAll((jsonDecode(await _deletedFile.readAsString()) as List).whereType<String>());
      }
    } catch (_) {}
    try {
      if (await _indexFile.exists()) {
        final list = jsonDecode(await _indexFile.readAsString()) as List;
        for (final t in list.map(SavedTrailer.fromJson).nonNulls) {
          if (await File(_join(root.path, t.folder, t.entry)).exists()) _index[t.key] = t;
        }
      }
    } catch (e) {
      log('Offline index unreadable, starting fresh', error: e);
    }
    // Remove leftovers (interrupted downloads, entries whose files vanished).
    if (cleanup && await root.exists()) {
      final keep = {for (final t in _index.values) t.folder};
      await for (final f in root.list()) {
        final name = f.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (f is Directory && !keep.contains(name)) {
          await f.delete(recursive: true).catchError((_) => f);
        }
      }
    }
  }

  Future<void> _saveIndex() async {
    await root.create(recursive: true);
    final tmp = File('${_indexFile.path}.tmp');
    await tmp.writeAsString(jsonEncode([for (final t in _index.values) t.toJson()]));
    await tmp.rename(_indexFile.path);
    notifyListeners();
  }

  /// Downloads one trailer of [game]. [maxTotalBytes]: storage limit for
  /// all saved trailers together (null = none).
  Future<SaveOutcome> save(
    Game game,
    Trailer trailer, {
    required bool hd,
    int? maxTotalBytes,
    bool Function()? cancelled,
  }) async {
    if (has(game.key)) return SaveOutcome.saved;
    final source = trailer.offlineSource(hd: hd);
    if (source == null) return SaveOutcome.unsupported;
    final budget = maxTotalBytes == null ? null : maxTotalBytes - totalBytes;
    if (budget != null && budget < 1024 * 1024) return SaveOutcome.full;

    final folder = folderName(game.key);
    final partial = Directory(_join(root.path, '$folder.part'));
    try {
      if (await partial.exists()) await partial.delete(recursive: true);
      await partial.create(recursive: true);
      final uri = Uri.parse(source);
      var (entry, bytes) = source == trailer.url && trailer.isHls
          ? await _saveHls(uri, partial, hd: hd, budget: budget, cancelled: cancelled)
          : await _saveFile(uri, partial, budget: budget, cancelled: cancelled);
      String? audio;
      if (entry.endsWith('.m3u8')) {
        // One plain video file (+ sound file) instead of many pieces.
        final joined = await joinHlsPieces(partial);
        if (joined != null) {
          (entry, audio, bytes) = joined;
          await _removePieces(partial, keep: {entry, ?audio});
        }
      }
      final done = Directory(_join(root.path, folder));
      if (await done.exists()) await done.delete(recursive: true);
      await partial.rename(done.path);
      _index[game.key] = SavedTrailer(
        key: game.key,
        title: game.title,
        system: game.systemLabel,
        folder: folder,
        entry: entry,
        audio: audio,
        trailerUrl: trailer.url,
        bytes: bytes,
        savedAt: DateTime.now(),
      );
      await _saveIndex();
      log('Saved offline: ${game.title} (${(bytes / 1e6).toStringAsFixed(1)} MB)');
      return SaveOutcome.saved;
    } on DownloadException catch (e) {
      await _deleteQuietly(partial);
      if (e.problem != DownloadProblem.cancelled) log('Offline save failed: ${game.title}: $e');
      return switch (e.problem) {
        DownloadProblem.tooBig => SaveOutcome.full,
        DownloadProblem.cancelled => SaveOutcome.cancelled,
        _ => SaveOutcome.failed,
      };
    } on HlsUnsupported catch (e) {
      await _deleteQuietly(partial);
      log('Offline save skipped: ${game.title}: $e');
      return SaveOutcome.unsupported;
    } catch (e) {
      await _deleteQuietly(partial);
      log('Offline save failed: ${game.title}', error: e);
      return SaveOutcome.failed;
    }
  }

  Future<(String, int)> _saveFile(
    Uri uri,
    Directory dir, {
    int? budget,
    bool Function()? cancelled,
  }) async {
    final ext = uri.path.toLowerCase().endsWith('.webm') ? 'webm' : 'mp4';
    final name = 'trailer.$ext';
    final bytes = await downloadTo(
      _client,
      uri,
      File(_join(dir.path, name)),
      maxBytes: budget,
      cancelled: cancelled,
    );
    return (name, bytes);
  }

  Future<(String, int)> _saveHls(
    Uri uri,
    Directory dir, {
    required bool hd,
    int? budget,
    bool Function()? cancelled,
  }) async {
    var used = 0;
    Future<String> text(Uri u) async {
      final f = File(_join(dir.path, '.download.tmp'));
      used += await downloadTo(_client, u, f, maxBytes: _left(budget, used), cancelled: cancelled);
      final s = await f.readAsString();
      await f.delete();
      return s;
    }

    Future<void> media(Uri u, String playlistName, String prefix) async {
      final local = localizeMediaPlaylist(await text(u), u, prefix);
      for (final (remote, name) in local.files) {
        used += await downloadTo(
          _client,
          remote,
          File(_join(dir.path, name)),
          maxBytes: _left(budget, used),
          cancelled: cancelled,
        );
      }
      await File(_join(dir.path, playlistName)).writeAsString(local.text);
    }

    final top = await text(uri);
    if (!HlsMaster.isMaster(top)) {
      await media(uri, 'video.m3u8', 'v');
      return ('video.m3u8', used);
    }
    final master = HlsMaster.parse(top);
    final variant = master.pick(hd: hd);
    if (variant == null) throw const HlsUnsupported('no video in playlist');
    final audio = master.audioFor(variant);
    await media(uri.resolve(variant.uri), 'video.m3u8', 'v');
    if (audio != null) await media(uri.resolve(audio.uri!), 'audio.m3u8', 'a');
    await File(_join(dir.path, 'master.m3u8')).writeAsString(localMaster(variant, audio));
    return ('master.m3u8', used);
  }

  /// Saved HLS trailers are many small pieces plus playlists. Windows'
  /// video player can't always follow those playlists from a local folder,
  /// so the pieces are joined into one ordinary video file (and one sound
  /// file): an fMP4 init + its fragments, or MPEG-TS pieces, concatenated
  /// in playlist order, play as a normal file.
  ///
  /// Turns [gameKey]'s saved trailer into joined files if it isn't yet
  /// (older saves). If that can't be done the broken save is dropped (the
  /// trailer then streams and is downloaded again later) and false is
  /// returned. One join per game at a time.
  Future<bool> makePlayable(String gameKey) =>
      _joining[gameKey] ??= _makePlayable(gameKey).whenComplete(() {
        // A block, not `=>`: remove() returns this very future, and
        // whenComplete would wait for it forever.
        _joining.remove(gameKey);
      });
  final Map<String, Future<bool>> _joining = {};

  Future<bool> _makePlayable(String gameKey) async {
    final t = _index[gameKey];
    if (t == null) return false;
    if (!t.entry.endsWith('.m3u8')) return true;
    final dir = Directory(_join(root.path, t.folder));
    String why;
    try {
      // Joined earlier (e.g. by another copy of the app) but the index
      // still names the playlist: use the joined files.
      final joined = await joinHlsPieces(dir) ?? await _joinedAlready(dir);
      if (joined != null) {
        final (video, audio, bytes) = joined;
        // Only now (both files complete) does the index point at them.
        _index[gameKey] = t.withFiles(video, audio, bytes);
        if (_mayChange) {
          await _saveIndex();
          await _removePieces(dir, keep: {video, ?audio});
        }
        return true;
      }
      why = await dir.exists() ? 'its piece list is missing' : 'its folder is missing';
    } catch (e) {
      why = '$e';
    }
    log('Saved trailer of ${t.title} can\'t be used ($why): streaming it instead');
    if (_mayChange) {
      await remove(gameKey);
    } else {
      _index.remove(gameKey);
    }
    return false;
  }

  /// `video.mp4|ts` (+ `audio.*`) already in [dir], as [joinHlsPieces]
  /// leaves them.
  static Future<(String, String?, int)?> _joinedAlready(Directory dir) async {
    Future<(String, int)?> find(String base) async {
      for (final ext in ['mp4', 'ts']) {
        final f = File(_join(dir.path, '$base.$ext'));
        if (await f.exists()) {
          final size = await f.length();
          if (size > 0) return ('$base.$ext', size);
        }
      }
      return null;
    }

    final video = await find('video');
    if (video == null) return null;
    final audio = await find('audio');
    return (video.$1, audio?.$1, video.$2 + (audio?.$2 ?? 0));
  }

  /// Joins `video.m3u8` (and `audio.m3u8`) pieces in [dir] into
  /// `video.<ext>` / `audio.<ext>`. Returns (video, audio, total bytes),
  /// or null if there is no video playlist.
  static Future<(String, String?, int)?> joinHlsPieces(Directory dir) async {
    Future<(String, int)?> join(String playlist, String base) async {
      final f = File(_join(dir.path, playlist));
      if (!await f.exists()) return null;
      final pieces = localPieces(await f.readAsString());
      if (pieces.isEmpty) return null;
      final mp4 = pieces.any((p) => p.endsWith('.mp4') || p.endsWith('.m4s'));
      final name = '$base.${mp4 ? 'mp4' : 'ts'}';
      final tmp = File(_join(dir.path, '$name.part'));
      final out = tmp.openWrite();
      try {
        for (final p in pieces) {
          await out.addStream(File(_join(dir.path, p)).openRead());
        }
      } finally {
        await out.close();
      }
      final size = await tmp.length();
      await tmp.rename(_join(dir.path, name));
      return (name, size);
    }

    final video = await join('video.m3u8', 'video');
    if (video == null) return null;
    final audio = await join('audio.m3u8', 'audio');
    return (video.$1, audio?.$1, video.$2 + (audio?.$2 ?? 0));
  }

  /// The local files a media playlist uses, in order, each once (init
  /// segment first).
  @visibleForTesting
  static List<String> localPieces(String playlist) {
    final out = <String>[];
    for (final raw in playlist.split('\n')) {
      final line = raw.trim();
      String? name;
      if (line.startsWith('#EXT-X-MAP:')) {
        name = RegExp(r'URI="([^"]*)"').firstMatch(line)?.group(1);
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        name = line;
      }
      if (name != null && !out.contains(name)) out.add(name);
    }
    return out;
  }

  static Future<void> _removePieces(Directory dir, {required Set<String> keep}) async {
    await for (final e in dir.list()) {
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (e is File && !keep.contains(name)) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }
  }

  static int? _left(int? budget, int used) => budget == null ? null : budget - used;

  Future<void> remove(String gameKey) async {
    final t = _index.remove(gameKey);
    if (t == null) return;
    await _deleteQuietly(Directory(_join(root.path, t.folder)));
    await _saveIndex();
  }

  /// Removes every saved trailer whose game [keep] says no to.
  Future<int> removeWhere(bool Function(SavedTrailer) test) async {
    final gone = _index.values.where(test).toList();
    for (final t in gone) {
      _index.remove(t.key);
      await _deleteQuietly(Directory(_join(root.path, t.folder)));
    }
    if (gone.isNotEmpty) await _saveIndex();
    return gone.length;
  }

  /// Deletes every saved trailer.
  Future<void> wipe() async {
    _index.clear();
    _deleted.clear();
    await _deleteQuietly(_deletedFile);
    await _deleteQuietly(root);
    notifyListeners();
  }

  /// A safe folder name for a game key like `epic:Fortnite`.
  @visibleForTesting
  static String folderName(String gameKey) {
    final safe = gameKey.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return safe.length > 80 ? safe.substring(0, 80) : safe;
  }

  static Future<void> _deleteQuietly(FileSystemEntity e) async {
    try {
      if (await e.exists()) await e.delete(recursive: true);
    } catch (err) {
      log('Could not delete ${e.path}', error: err);
    }
  }

  static String _join(String a, [String? b, String? c]) => [a, ?b, ?c].join(Platform.pathSeparator);
}

/// Human-readable size: "845 MB", "1.8 GB".
String formatBytes(int bytes) {
  if (bytes < 1000 * 1000) return '${(bytes / 1000).round()} KB';
  if (bytes < 1000 * 1000 * 1000) return '${(bytes / 1e6).round()} MB';
  return '${(bytes / 1e9).toStringAsFixed(1)} GB';
}
