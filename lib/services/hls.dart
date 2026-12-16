/// Just enough HLS (.m3u8) handling to save a stream to disk and play it
/// back from there: pick one video variant (+ its audio), then rewrite each
/// playlist so it points at local files instead of the web.
library;

/// One `#EXT-X-STREAM-INF` entry of a master playlist.
class HlsVariant {
  final String infLine; // the #EXT-X-STREAM-INF line, verbatim
  final String uri;
  final int bandwidth;
  final int? height;
  final String? audioGroup;
  const HlsVariant(this.infLine, this.uri, this.bandwidth, this.height, this.audioGroup);
}

/// One `#EXT-X-MEDIA:TYPE=AUDIO` entry.
class HlsAudio {
  final String line; // verbatim
  final String groupId;
  final String? uri;
  final bool isDefault;
  const HlsAudio(this.line, this.groupId, this.uri, this.isDefault);
}

class HlsMaster {
  final List<HlsVariant> variants;
  final List<HlsAudio> audio;
  const HlsMaster(this.variants, this.audio);

  static bool isMaster(String text) => text.contains('#EXT-X-STREAM-INF');

  static HlsMaster parse(String text) {
    final variants = <HlsVariant>[];
    final audio = <HlsAudio>[];
    final lines = _lines(text);
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final a = attributes(line);
        // The URI is the next line that isn't a tag or blank.
        var j = i + 1;
        while (j < lines.length && (lines[j].isEmpty || lines[j].startsWith('#'))) {
          j++;
        }
        if (j >= lines.length) break;
        final res = a['RESOLUTION'];
        final height = res == null ? null : int.tryParse(res.split('x').last);
        variants.add(
          HlsVariant(line, lines[j], int.tryParse(a['BANDWIDTH'] ?? '') ?? 0, height, a['AUDIO']),
        );
        i = j;
      } else if (line.startsWith('#EXT-X-MEDIA:')) {
        final a = attributes(line);
        if (a['TYPE'] != 'AUDIO') continue;
        audio.add(HlsAudio(line, a['GROUP-ID'] ?? '', a['URI'], a['DEFAULT'] == 'YES'));
      }
    }
    return HlsMaster(variants, audio);
  }

  /// [hd]: the best variant up to 1080p. Otherwise the one closest to 480p.
  HlsVariant? pick({required bool hd}) {
    if (variants.isEmpty) return null;
    final sorted = [...variants]..sort((a, b) => a.bandwidth.compareTo(b.bandwidth));
    if (hd) {
      final ok = sorted.where((v) => (v.height ?? 0) <= 1080).toList();
      return ok.isNotEmpty ? ok.last : sorted.first;
    }
    final withHeight = sorted.where((v) => v.height != null).toList();
    if (withHeight.isEmpty) return sorted.first;
    withHeight.sort((a, b) => (a.height! - 480).abs().compareTo((b.height! - 480).abs()));
    return withHeight.first;
  }

  /// The audio track to go with [variant]: its group's default, else the
  /// group's first. Null if audio is muxed into the video.
  HlsAudio? audioFor(HlsVariant variant) {
    final group = variant.audioGroup;
    if (group == null) return null;
    final inGroup = audio.where((a) => a.groupId == group && a.uri != null).toList();
    if (inGroup.isEmpty) return null;
    return inGroup.where((a) => a.isDefault).firstOrNull ?? inGroup.first;
  }
}

/// A media playlist rewritten for local files.
class LocalPlaylist {
  final String text;

  /// Remote file → local file name, in playlist order, each once.
  final List<(Uri, String)> files;
  const LocalPlaylist(this.text, this.files);
}

/// Thrown for playlists we can't save (encrypted, live).
class HlsUnsupported implements Exception {
  final String message;
  const HlsUnsupported(this.message);
  @override
  String toString() => message;
}

/// Rewrites a media playlist: every segment and `#EXT-X-MAP` URI becomes a
/// local file named `<prefix><n>.<ext>`. Everything else is kept as is
/// (byte ranges keep working because one remote file maps to one local file).
LocalPlaylist localizeMediaPlaylist(String text, Uri base, String prefix) {
  if (!text.contains('#EXT-X-ENDLIST')) {
    throw const HlsUnsupported('live stream');
  }
  final names = <Uri, String>{};
  final files = <(Uri, String)>[];
  String local(String ref) {
    final remote = base.resolve(ref);
    return names.putIfAbsent(remote, () {
      final name = '$prefix${(names.length + 1).toString().padLeft(4, '0')}.${_ext(remote)}';
      files.add((remote, name));
      return name;
    });
  }

  final out = StringBuffer();
  for (final line in _lines(text)) {
    if (line.startsWith('#EXT-X-KEY:')) {
      final method = attributes(line)['METHOD'];
      if (method != null && method != 'NONE') throw const HlsUnsupported('encrypted');
      out.writeln(line);
    } else if (line.startsWith('#EXT-X-MAP:')) {
      out.writeln(_replaceUri(line, local));
    } else if (line.isNotEmpty && !line.startsWith('#')) {
      out.writeln(local(line));
    } else {
      out.writeln(line);
    }
  }
  return LocalPlaylist(out.toString(), files);
}

/// A master playlist with just the chosen variant (and audio), pointing at
/// `video.m3u8` / `audio.m3u8`.
String localMaster(HlsVariant variant, HlsAudio? audio) {
  final out = StringBuffer('#EXTM3U\n');
  if (audio != null) out.writeln(_replaceUri(audio.line, (_) => 'audio.m3u8'));
  out
    ..writeln(variant.infLine)
    ..writeln('video.m3u8');
  return out.toString();
}

/// `KEY=value,KEY="quoted, value"` attributes of a tag line.
Map<String, String> attributes(String line) {
  final colon = line.indexOf(':');
  if (colon < 0) return const {};
  final result = <String, String>{};
  final re = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)');
  for (final m in re.allMatches(line.substring(colon + 1))) {
    var v = m.group(2)!;
    if (v.startsWith('"') && v.endsWith('"') && v.length >= 2) v = v.substring(1, v.length - 1);
    result[m.group(1)!] = v;
  }
  return result;
}

String _replaceUri(String line, String Function(String) map) =>
    line.replaceFirstMapped(RegExp(r'URI="([^"]*)"'), (m) => 'URI="${map(m.group(1)!)}"');

List<String> _lines(String text) => [for (final l in text.split('\n')) l.trim()];

/// File extension for a local copy. Kept from the remote name because the
/// video player checks that segment extensions look right.
String _ext(Uri uri) {
  final last = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
  final dot = last.lastIndexOf('.');
  final ext = dot < 0 ? '' : last.substring(dot + 1).toLowerCase();
  return RegExp(r'^[a-z0-9]{1,5}$').hasMatch(ext) ? ext : 'ts';
}
