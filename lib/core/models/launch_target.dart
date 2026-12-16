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

/// An Android intent (emulators, DroidDeck). Mirrors what ES-DE sends.
final class IntentLaunch extends LaunchTarget {
  /// `package/activity`, or null to let Android pick by [action].
  final String? component;
  final String? action;
  final List<String> categories;
  final IntentValue? data;
  final String? mimeType;
  final Map<String, IntentExtra> extras;

  /// `clearTask`, `clearTop`, `noHistory`.
  final Set<String> flags;

  const IntentLaunch({
    this.component,
    this.action,
    this.categories = const [],
    this.data,
    this.mimeType,
    this.extras = const {},
    this.flags = const {},
  });

  String? get package => component?.split('/').first;

  Map<String, Object?> toMap() => {
    'component': component,
    'action': action,
    'categories': categories,
    'data': data?.toMap(),
    'mimeType': mimeType,
    'extras': {for (final e in extras.entries) e.key: e.value.toMap()},
    'flags': flags.toList(),
  };

  @override
  String toString() => 'intent $component ${action ?? ''} ${data ?? ''} $extras';
}

/// A text value, or a file that Android must hand over as a content:// link.
final class IntentValue {
  /// `text` (as is), `saf` (storage-access link, like ES-DE's %ROMSAF%) or
  /// `provider` (our own file link, like %ROMPROVIDER%).
  final String kind;
  final String value;
  const IntentValue.text(this.value) : kind = 'text';
  const IntentValue.saf(this.value) : kind = 'saf';
  const IntentValue.provider(this.value) : kind = 'provider';

  Map<String, String> toMap() => {'kind': kind, 'value': value};

  @override
  bool operator ==(Object other) =>
      other is IntentValue && other.kind == kind && other.value == value;
  @override
  int get hashCode => Object.hash(kind, value);
  @override
  String toString() => kind == 'text' ? value : '$kind:$value';
}

/// An intent extra: text (or file link), true/false, whole number or list.
final class IntentExtra {
  final String type; // string, bool, int, array
  final Object value; // IntentValue, bool, int, List<String>
  const IntentExtra.string(IntentValue v) : type = 'string', value = v;
  const IntentExtra.boolean(bool v) : type = 'bool', value = v;
  const IntentExtra.integer(int v) : type = 'int', value = v;
  const IntentExtra.array(List<String> v) : type = 'array', value = v;

  Map<String, Object> toMap() => {
    'type': type,
    'value': value is IntentValue ? (value as IntentValue).toMap() : value,
  };

  @override
  bool operator ==(Object other) =>
      other is IntentExtra && other.type == type && '${other.value}' == '$value';
  @override
  int get hashCode => Object.hash(type, '$value');
  @override
  String toString() => '$value';
}

/// A game that can't be started from here; [reason] says why (shown when
/// the user tries, e.g. "Cemu isn't installed").
final class UnavailableLaunch extends LaunchTarget {
  final String reason;
  const UnavailableLaunch(this.reason);
  @override
  String toString() => 'unavailable: $reason';
}
