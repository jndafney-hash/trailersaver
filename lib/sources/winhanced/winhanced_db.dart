import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

/// Read-only access to Winhanced's `library.db`.
///
/// Opened as an SQLite URI with `mode=ro&immutable=1`: SQLite takes no locks
/// and writes nothing (no -wal/-shm/journal files), so TrailerSaver can never
/// change or block Winhanced's data. Columns are selected by name only if
/// they exist, so a Winhanced update that adds/removes columns doesn't break us.
class WinhancedDb {
  /// Columns TrailerSaver uses. Everything else (accounts, friends, tokens,
  /// achievements...) is never read.
  static const wanted = [
    'game_id',
    'source',
    'name',
    'platform',
    'is_installed',
    'is_hidden',
    'is_catalog_only',
    'is_demo',
    'launch_command',
    'launch_args',
    'launch_working_dir',
    'executable_path',
  ];
  static const required = ['game_id', 'source', 'name'];

  /// Rows of the games table (only [wanted] columns that exist).
  static List<Map<String, Object?>> readGames(String dbPath) {
    final db = sqlite3.open(_readOnlyUri(dbPath), mode: OpenMode.readOnly, uri: true);
    try {
      final existing = {
        for (final row in db.select('PRAGMA table_info(games)')) row['name'] as String,
      };
      final missing = required.where((c) => !existing.contains(c));
      if (missing.isNotEmpty) {
        throw FormatException('games table has no ${missing.join(', ')} column');
      }
      final cols = wanted.where(existing.contains).join(', ');
      return [
        for (final row in db.select('SELECT $cols FROM games'))
          {for (final c in row.keys) c: row[c]},
      ];
    } finally {
      db.close();
    }
  }

  static String _readOnlyUri(String path) {
    final segments = path
        .replaceAll(r'\', '/')
        .split('/')
        .map((s) => Uri.encodeComponent(s).replaceAll('%3A', ':'))
        .join('/');
    final abs = segments.startsWith('/') ? segments : '/$segments';
    return 'file://$abs?mode=ro&immutable=1';
  }

  static bool exists(String dbPath) => File(dbPath).existsSync();
}
