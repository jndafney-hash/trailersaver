/// How to start a game: a URI handled by a launcher (Steam, Epic, GOG, ...)
/// or a command line (emulators).
sealed class LaunchTarget {
  const LaunchTarget();
}

final class UriLaunch extends LaunchTarget {
  /// Kept as text: parsing into a [Uri] lowercases the "host" part, and
  /// schemes like `goggalaxy://openGameView/...` are case-sensitive.
  final String uri;
  const UriLaunch(this.uri);

  String get scheme => uri.split(':').first;

  @override
  String toString() => uri;

  @override
  bool operator ==(Object other) => other is UriLaunch && other.uri == uri;

  @override
  int get hashCode => uri.hashCode;
}

final class CommandLaunch extends LaunchTarget {
  final String executable;
  final List<String> arguments;
  final String? workingDirectory;

  const CommandLaunch(this.executable, this.arguments, {this.workingDirectory});

  @override
  String toString() => [executable, ...arguments].join(' ');
}
