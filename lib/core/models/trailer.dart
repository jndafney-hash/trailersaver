/// One playable video for a game.
class Trailer {
  /// What the player streams (may be an adaptive HLS/DASH stream).
  final String url;
  final String? title;
  final String? thumbnail;

  /// Plain video files, when the store offers them: the best one ([hdFile])
  /// and a smaller one ([sdFile]). Used for saving trailers offline.
  final String? hdFile;
  final String? sdFile;

  const Trailer({required this.url, this.title, this.thumbnail, this.hdFile, this.sdFile});

  /// An HLS (.m3u8) stream rather than a single file.
  bool get isHls => _ext(url) == 'm3u8';

  /// What to download to keep this trailer offline: a plain video file if
  /// there is one ([hd] picks the bigger one), else the HLS playlist. Null
  /// if neither exists (DASH-only trailers can't be saved).
  /// A video file on this device (ES-DE's downloaded media), not a stream.
  bool get isLocal => !url.startsWith('http://') && !url.startsWith('https://');

  /// Whether [source] may be handed to the video player: a secure web
  /// address, or a file on this device. The player also understands
  /// special addresses (filters, other programs' streams, ...) that a
  /// tampered trailer list could misuse; those are refused.
  static bool safeToPlay(String source) {
    final s = source.trim();
    if (s.isEmpty) return false;
    final scheme = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):').firstMatch(s)?.group(1)?.toLowerCase();
    if (scheme == null) return true; // a relative or Unix path
    if (scheme == 'https') return Uri.tryParse(s)?.host.isNotEmpty ?? false;
    // A Windows drive path: C:\... or C:/...
    return scheme.length == 1 && s.length > 2 && (s[2] == '\\' || s[2] == '/');
  }

  String? offlineSource({required bool hd}) {
    if (isLocal) return null; // already on the device
    final direct = hd ? (hdFile ?? sdFile) : (sdFile ?? hdFile);
    if (direct != null) return direct;
    if (isHls || const {'mp4', 'webm', 'm4v', 'mkv'}.contains(_ext(url))) return url;
    return null;
  }

  static String _ext(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    final dot = path.lastIndexOf('.');
    return dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  }

  Map<String, dynamic> toJson() => {
    'url': url,
    if (title != null) 'title': title,
    if (thumbnail != null) 'thumbnail': thumbnail,
    if (hdFile != null) 'hd': hdFile,
    if (sdFile != null) 'sd': sdFile,
  };

  factory Trailer.fromJson(Map<String, dynamic> json) => Trailer(
    url: json['url'] as String,
    title: json['title'] as String?,
    thumbnail: json['thumbnail'] as String?,
    hdFile: json['hd'] as String?,
    sdFile: json['sd'] as String?,
  );

  @override
  bool operator ==(Object other) => other is Trailer && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
