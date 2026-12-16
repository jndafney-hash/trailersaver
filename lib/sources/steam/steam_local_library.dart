import 'dart:io';

import '../../core/log.dart';
import 'vdf.dart';

/// Reads which Steam games are installed on this PC from Steam's own files
/// (read-only): `steamapps/libraryfolders.vdf` lists every library folder,
/// and each installed game has a `steamapps/appmanifest_<appid>.acf`.
class SteamLocalLibrary {
  /// Steam's install folder, or null if Steam isn't installed here.
  final Future<String?> Function() findSteamRoot;

  SteamLocalLibrary({required this.findSteamRoot});

  /// App ids of fully installed games, or null when Steam can't be found
  /// (callers then treat install state as unknown).
  Future<Set<String>?> installedAppIds() async {
    try {
      final root = await findSteamRoot();
      if (root == null) return null;
      final installed = <String>{};
      for (final folder in await _libraryFolders(root)) {
        final steamapps = Directory(_join(folder, 'steamapps'));
        if (!await steamapps.exists()) continue;
        await for (final f in steamapps.list()) {
          final name = f.uri.pathSegments.last;
          final m = RegExp(r'^appmanifest_(\d+)\.acf$').firstMatch(name);
          if (m == null || f is! File) continue;
          if (isFullyInstalled(await f.readAsString())) installed.add(m[1]!);
        }
      }
      return installed;
    } catch (e) {
      log('Could not read Steam install folders', error: e);
      return null;
    }
  }

  Future<List<String>> _libraryFolders(String root) async {
    final folders = <String>{root};
    final file = File(_join(_join(root, 'steamapps'), 'libraryfolders.vdf'));
    if (await file.exists()) folders.addAll(parseLibraryFolders(await file.readAsString()));
    return folders.toList();
  }

  /// Library folder paths from `libraryfolders.vdf` (old and new formats).
  static List<String> parseLibraryFolders(String text) {
    final parsed = Vdf.parse(text);
    final root = parsed.entries
        .where((e) => e.key.toLowerCase() == 'libraryfolders')
        .firstOrNull
        ?.value;
    if (root is! Map) return const [];
    return [
      for (final MapEntry(:key, :value) in root.entries)
        if (int.tryParse(key) != null)
          if (value is Map && value['path'] is String)
            value['path'] as String
          else if (value is String)
            value, // pre-2021 format: "1" "D:\\SteamLibrary"
    ];
  }

  /// StateFlags bit 4 = fully installed. Games mid-download or needing an
  /// update without content still count as installed if that bit is set.
  static bool isFullyInstalled(String acf) {
    final state = Vdf.parse(acf)['AppState'];
    if (state is! Map) return false;
    final flags = int.tryParse('${state['StateFlags']}') ?? 0;
    return flags & 4 != 0;
  }

  static String _join(String a, String b) =>
      a.endsWith('/') || a.endsWith('\\') ? '$a$b' : '$a${Platform.pathSeparator}$b';
}
