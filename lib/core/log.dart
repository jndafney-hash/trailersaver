import 'dart:developer' as developer;

final _keyPattern = RegExp(r'([?&]key=)[^&\s]+', caseSensitive: false);

/// Removes Steam API keys from text before it is logged or shown.
String redact(String text) => text.replaceAllMapped(_keyPattern, (m) => '${m[1]}***');

void log(String message, {Object? error}) {
  developer.log(
    redact(message),
    name: 'TrailerSaver',
    error: error == null ? null : redact('$error'),
  );
}
