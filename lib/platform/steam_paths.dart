import 'dart:io';

/// Where Steam is installed on this machine, or null.
/// Windows: the SteamPath registry value, then the default folders.
Future<String?> findSteamRoot() async {
  final candidates = <String>[];
  if (Platform.isWindows) {
    try {
      final r = await Process.run('reg', [
        'query',
        r'HKCU\Software\Valve\Steam',
        '/v',
        'SteamPath',
      ]);
      final m = RegExp(r'SteamPath\s+REG_SZ\s+(.+)').firstMatch('${r.stdout}');
      if (m != null) candidates.add(m[1]!.trim().replaceAll('/', r'\'));
    } catch (_) {}
    for (final env in ['ProgramFiles(x86)', 'ProgramFiles']) {
      final base = Platform.environment[env];
      if (base != null) candidates.add('$base\\Steam');
    }
  } else if (Platform.isLinux) {
    final home = Platform.environment['HOME'];
    if (home != null) {
      candidates.addAll(['$home/.steam/steam', '$home/.local/share/Steam']);
    }
  }
  for (final c in candidates) {
    if (await Directory(c).exists()) return c;
  }
  return null;
}
