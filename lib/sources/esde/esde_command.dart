import '../../core/models/launch_target.dart';

/// What [buildIntent] needs to know about the game and the device.
class EsdeLaunchContext {
  final String romPath; // full path of the game file/folder
  final String romRoot; // ES-DE's ROM directory
  final Map<String, List<String>> findRules;

  /// Whether an Android package is installed.
  final bool Function(String package) isInstalled;

  /// Reads a small text file (for %INJECT%), null if missing.
  final String? Function(String path) readFile;

  final String externalData; // /storage/emulated/0
  final String internalData; // /data/data

  const EsdeLaunchContext({
    required this.romPath,
    required this.romRoot,
    required this.findRules,
    required this.isInstalled,
    required this.readFile,
    this.externalData = '/storage/emulated/0',
    this.internalData = '/data/data',
  });
}

/// Why a command can't be used.
class EsdeLaunchProblem {
  final String message;

  /// The emulator isn't installed (another command might work).
  final bool missingEmulator;
  const EsdeLaunchProblem(this.message, {this.missingEmulator = false});
  @override
  String toString() => message;
}

/// Turns an ES-DE Android `<command>` into an [IntentLaunch], the way ES-DE
/// does: `%EMULATOR_X%` picks the first installed app from the find rules,
/// then `%ACTION%=`, `%DATA%=`, `%EXTRA_name%=` ... describe the intent.
/// Returns [EsdeLaunchProblem] if it can't be done.
Object buildIntent(String command, EsdeLaunchContext ctx) {
  // Directives start a new argument; their value runs to the next one, so
  // paths with spaces stay intact.
  final directive = RegExp(
    r'%(EMULATOR_[^%\s]+|ACTION|CATEGORY|MIMETYPE|DATA|EXTRA_[^%\s]+|EXTRABOOL_[^%\s]+|'
    r'EXTRAINTEGER_[^%\s]+|EXTRAARRAY_[^%\s]+|EXTRASTRINGARRAY_[^%\s]+|'
    r'ACTIVITY_CLEAR_TASK|ACTIVITY_CLEAR_TOP|ACTIVITY_NO_HISTORY|ANDROIDAPP)%',
  );
  final matches = directive.allMatches(command).toList();
  if (matches.isEmpty) return const EsdeLaunchProblem('This system has no Android launch command.');

  String? component;
  String? package;
  String? action;
  String? mimeType;
  IntentValue? data;
  final categories = <String>[];
  final extras = <String, IntentExtra>{};
  final flags = <String>{};

  final romDir = _dirname(ctx.romPath);
  final fileName = ctx.romPath.split('/').last;
  final dot = fileName.lastIndexOf('.');
  final baseName = dot > 0 ? fileName.substring(0, dot) : fileName;

  String vars(String v) {
    var s = v
        .replaceAll('%ROMRAW%', ctx.romPath)
        .replaceAll('%ROM%', ctx.romPath)
        .replaceAll('%ROMPATHRAW%', ctx.romRoot)
        .replaceAll('%ROMPATH%', ctx.romRoot)
        .replaceAll('%GAMEDIRRAW%', romDir)
        .replaceAll('%GAMEDIR%', romDir)
        .replaceAll('%BASENAME%', baseName)
        .replaceAll('%FILENAME%', fileName)
        .replaceAll('%EXTERNALDATA%', ctx.externalData)
        .replaceAll('%INTERNALDATA%', ctx.internalData)
        .replaceAll('%ANDROIDPACKAGE%', package ?? '');
    // %INJECT%=file: the file's contents (relative files are next to the game).
    s = s.replaceAllMapped(RegExp(r'%INJECT%=([^,\s]+)'), (m) {
      var f = m.group(1)!;
      if (!f.startsWith('/')) f = '$romDir/$f';
      return (ctx.readFile(f) ?? '').trim();
    });
    return s;
  }

  IntentValue value(String raw) {
    final t = raw.trim();
    if (t == '%ROMSAF%') return IntentValue.saf(ctx.romPath);
    if (t == '%ROMPROVIDER%') return IntentValue.provider(ctx.romPath);
    return IntentValue.text(vars(t));
  }

  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    final key = m.group(1)!;
    final end = i + 1 < matches.length ? matches[i + 1].start : command.length;
    var arg = command.substring(m.end, end).trim();
    if (arg.startsWith('=')) arg = arg.substring(1).trim();
    if (arg.length >= 2 && arg.startsWith('"') && arg.endsWith('"')) {
      arg = arg.substring(1, arg.length - 1);
    }

    if (key.startsWith('EMULATOR_')) {
      final name = key.substring('EMULATOR_'.length).toUpperCase();
      final choices = ctx.findRules[name] ?? const [];
      final found = choices.where((c) => ctx.isInstalled(c.split('/').first)).firstOrNull;
      if (found == null) {
        return EsdeLaunchProblem(
          '${_pretty(name)} isn\'t installed (or ES-DE\'s rules don\'t know it).',
          missingEmulator: true,
        );
      }
      component = found;
      package = found.split('/').first;
    } else if (key == 'ACTION') {
      action = vars(arg);
    } else if (key == 'CATEGORY') {
      categories.add(vars(arg));
    } else if (key == 'MIMETYPE') {
      mimeType = vars(arg);
    } else if (key == 'DATA') {
      data = value(arg);
    } else if (key.startsWith('EXTRA_')) {
      extras[key.substring(6)] = IntentExtra.string(value(arg));
    } else if (key.startsWith('EXTRABOOL_')) {
      extras[key.substring(10)] = IntentExtra.boolean(vars(arg).toLowerCase() == 'true');
    } else if (key.startsWith('EXTRAINTEGER_')) {
      final n = int.tryParse(vars(arg));
      if (n == null) return EsdeLaunchProblem('Couldn\'t read a number for ${key.substring(13)}.');
      extras[key.substring(13)] = IntentExtra.integer(n);
    } else if (key.startsWith('EXTRAARRAY_') || key.startsWith('EXTRASTRINGARRAY_')) {
      final name = key.substring(key.indexOf('_') + 1);
      extras[name] = IntentExtra.array([for (final p in vars(arg).split(',')) p.trim()]);
    } else if (key == 'ACTIVITY_CLEAR_TASK') {
      flags.add('clearTask');
    } else if (key == 'ACTIVITY_CLEAR_TOP') {
      flags.add('clearTop');
    } else if (key == 'ACTIVITY_NO_HISTORY') {
      flags.add('noHistory');
    } else if (key == 'ANDROIDAPP') {
      return const EsdeLaunchProblem('Android app shortcuts aren\'t supported yet.');
    }
  }
  if (component == null && action == null) {
    return const EsdeLaunchProblem('The launch command names no emulator.');
  }
  // Values may mention %ANDROIDPACKAGE%, known only once the emulator was
  // found; ES-DE puts the emulator first, so it is set by then.
  return IntentLaunch(
    component: component,
    action: action,
    categories: categories,
    data: data,
    mimeType: mimeType,
    extras: extras,
    flags: flags,
  );
}

String _dirname(String path) {
  final i = path.lastIndexOf('/');
  return i <= 0 ? '/' : path.substring(0, i);
}

/// "MAME4DROID-CURRENT" → "Mame4droid current".
String _pretty(String name) {
  final s = name.replaceAll(RegExp(r'[-_]'), ' ').toLowerCase();
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
