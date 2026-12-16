import 'dart:io';

/// Winhanced's library database, or null when not on Windows.
String? winhancedLibraryPath() {
  if (!Platform.isWindows) return null;
  final local = Platform.environment['LOCALAPPDATA'];
  if (local == null) return null;
  return '$local\\Winhanced\\library.db';
}
