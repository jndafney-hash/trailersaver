/// What the user typed in the "Steam ID" box, classified.
sealed class SteamIdInput {
  const SteamIdInput();

  /// Accepts a SteamID64, a profile URL (`/profiles/<id>` or `/id/<name>`) or a
  /// bare custom URL name. Returns null for empty input.
  static SteamIdInput? parse(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    final url = RegExp(r'steamcommunity\.com/(profiles|id)/([^/?#\s]+)')
        .firstMatch(text);
    if (url != null) {
      return url[1] == 'profiles' && _isId64(url[2]!)
          ? SteamId64(url[2]!)
          : VanityName(url[2]!);
    }
    if (_isId64(text)) return SteamId64(text);
    return VanityName(text);
  }

  static bool _isId64(String s) => RegExp(r'^7656\d{13}$').hasMatch(s);
}

final class SteamId64 extends SteamIdInput {
  final String value;
  const SteamId64(this.value);
}

final class VanityName extends SteamIdInput {
  final String value;
  const VanityName(this.value);
}
