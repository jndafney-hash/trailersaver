import 'package:xml/xml.dart';

/// One system from ES-DE's `es_systems.xml` (Android version).
class EsdeSystem {
  final String name; // folder-style id: snes, wiiu, steam
  final String fullName; // "Nintendo SNES (Super Nintendo)"
  final String path; // usually %ROMPATH%/snes
  final Set<String> extensions; // lowercase, with dot
  final List<(String label, String command)> commands;

  const EsdeSystem({
    required this.name,
    required this.fullName,
    required this.path,
    required this.extensions,
    required this.commands,
  });

  /// The command for [label] (an alternative emulator picked in ES-DE),
  /// else the default (first) one.
  String? commandFor(String? label) {
    if (label != null) {
      for (final (l, c) in commands) {
        if (l == label) return c;
      }
    }
    return commands.isEmpty ? null : commands.first.$2;
  }

  /// Folder holding this system's games.
  String romFolder(String romRoot) => path.replaceAll('%ROMPATH%', romRoot).replaceAll('\\', '/');
}

/// Parses `es_systems.xml`. Bad XML gives an empty map.
Map<String, EsdeSystem> parseSystems(String xml) {
  final result = <String, EsdeSystem>{};
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml);
  } catch (_) {
    return result;
  }
  for (final s in doc.findAllElements('system')) {
    String text(String tag) => s.getElement(tag)?.innerText.trim() ?? '';
    final name = text('name');
    if (name.isEmpty) continue;
    result[name] = EsdeSystem(
      name: name,
      fullName: text('fullname').isEmpty ? name : text('fullname'),
      path: text('path').isEmpty ? '%ROMPATH%/$name' : text('path'),
      extensions: {
        for (final e in text('extension').split(RegExp(r'\s+')))
          if (e.isNotEmpty) e.toLowerCase(),
      },
      commands: [
        for (final c in s.findElements('command'))
          (c.getAttribute('label') ?? '', c.innerText.trim()),
      ],
    );
  }
  return result;
}

/// Parses `es_find_rules.xml`: emulator name → `package/activity` choices,
/// in order of preference.
Map<String, List<String>> parseFindRules(String xml) {
  final result = <String, List<String>>{};
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml);
  } catch (_) {
    return result;
  }
  for (final e in doc.findAllElements('emulator')) {
    final name = e.getAttribute('name');
    if (name == null) continue;
    result[name.toUpperCase()] = [
      for (final r in e.findElements('rule'))
        if (r.getAttribute('type') == 'androidpackage')
          for (final entry in r.findElements('entry'))
            if (entry.innerText.trim().isNotEmpty) entry.innerText.trim(),
    ];
  }
  return result;
}

/// One `<game>` (or `<folder>`) from a gamelist.xml.
class GamelistEntry {
  final String path; // relative to the system folder, without "./"
  final String? name;
  final bool hidden;
  final String? altEmulator;
  const GamelistEntry(this.path, this.name, this.hidden, this.altEmulator);
}

class Gamelist {
  /// The system-wide alternative emulator chosen in ES-DE, if any.
  final String? alternativeEmulator;
  final Map<String, GamelistEntry> byPath;
  const Gamelist(this.alternativeEmulator, this.byPath);

  static const empty = Gamelist(null, {});

  static Gamelist parse(String xml) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(xml);
    } catch (_) {
      return empty;
    }
    final alt = doc
        .findAllElements('alternativeEmulator')
        .firstOrNull
        ?.getElement('label')
        ?.innerText
        .trim();
    final entries = <String, GamelistEntry>{};
    for (final g in [...doc.findAllElements('game'), ...doc.findAllElements('folder')]) {
      final raw = g.getElement('path')?.innerText.trim();
      if (raw == null || raw.isEmpty) continue;
      final path = normalizeRelative(raw);
      String? t(String tag) {
        final v = g.getElement(tag)?.innerText.trim();
        return v == null || v.isEmpty ? null : v;
      }

      entries[path] = GamelistEntry(path, t('name'), t('hidden') == 'true', t('altemulator'));
    }
    return Gamelist(alt == null || alt.isEmpty ? null : alt, entries);
  }
}

/// "./sub/Game.zip" → "sub/Game.zip", with forward slashes.
String normalizeRelative(String p) {
  var s = p.replaceAll('\\', '/');
  while (s.startsWith('./')) {
    s = s.substring(2);
  }
  return s;
}

/// `es_settings.xml` values TrailerSaver needs.
({String? romDirectory, String? mediaDirectory}) parseEsSettings(String xml) {
  String? value(String name) {
    final m = RegExp('name="$name"\\s+value="([^"]*)"').firstMatch(xml);
    final v = m?.group(1);
    return v == null || v.trim().isEmpty ? null : _unescape(v.trim());
  }

  return (romDirectory: value('ROMDirectory'), mediaDirectory: value('MediaDirectory'));
}

String _unescape(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&apos;', "'")
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>');
