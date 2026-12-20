import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../log.dart';

/// A cached value and when it was stored.
class CacheEntry {
  final DateTime storedAt;
  final Object? value;
  const CacheEntry(this.storedAt, this.value);
}

/// A small persistent key/value store: one JSON file per namespace, kept in
/// memory and written back to disk shortly after each change.
///
/// Entries never expire on their own; callers pass a max age to [get]. Old
/// entries stay readable with [getStale], which is what lets the app keep
/// working offline.
class JsonCache {
  final File file;
  final DateTime Function() now;
  final Duration flushDelay;
  final Map<String, CacheEntry> _entries = {};
  Timer? _flushTimer;

  JsonCache._(this.file, this.now, this.flushDelay);

  static Future<JsonCache> open(
    Directory dir,
    String namespace, {
    DateTime Function()? now,
    Duration flushDelay = const Duration(seconds: 2),
  }) async {
    final cache = JsonCache._(
      File('${dir.path}${Platform.pathSeparator}$namespace.json'),
      now ?? DateTime.now,
      flushDelay,
    );
    await cache._load();
    return cache;
  }

  Future<void> _load() async {
    try {
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      for (final MapEntry(:key, :value) in decoded.entries) {
        if (value is Map<String, dynamic> && value['t'] is int) {
          _entries[key] = CacheEntry(
            DateTime.fromMillisecondsSinceEpoch(value['t'] as int),
            value['v'],
          );
        }
      }
    } catch (e) {
      // A corrupt cache must never stop the app; start empty.
      log('Ignoring unreadable cache ${file.path}', error: e);
    }
  }

  /// The value for [key] if it was stored less than [maxAge] ago.
  Object? get(String key, Duration maxAge) {
    final entry = _entries[key];
    if (entry == null) return null;
    if (now().difference(entry.storedAt) > maxAge) return null;
    return entry.value;
  }

  /// The value for [key] however old it is.
  Object? getStale(String key) => _entries[key]?.value;

  bool containsKey(String key) => _entries.containsKey(key);

  void put(String key, Object? value) {
    _entries[key] = CacheEntry(now(), value);
    _scheduleFlush();
  }

  Future<void> clear() async {
    _entries.clear();
    await flush();
  }

  void _scheduleFlush() {
    _flushTimer?.cancel();
    _flushTimer = Timer(flushDelay, flush);
  }

  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    try {
      await file.parent.create(recursive: true);
      final data = {
        for (final MapEntry(:key, :value) in _entries.entries)
          key: {'t': value.storedAt.millisecondsSinceEpoch, 'v': value.value},
      };
      // Write to a temp file and rename so a crash can't leave half a file.
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      await tmp.rename(file.path);
    } catch (e) {
      log('Could not write cache ${file.path}', error: e);
    }
  }
}
