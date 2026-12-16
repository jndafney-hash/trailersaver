// When TrailerSaver's own idle timer should start the trailers (Windows).
// Pure logic; the Windows readings come from `platform/idle_watcher.dart`.

/// One controller reading (XInput): buttons, triggers and sticks.
class PadState {
  final int buttons;
  final int leftTrigger;
  final int rightTrigger;
  final List<int> sticks; // lx, ly, rx, ry (-32768..32767)
  const PadState(this.buttons, this.leftTrigger, this.rightTrigger, this.sticks);

  /// A real change, not stick drift or trigger noise.
  bool differsFrom(PadState o) {
    if (buttons != o.buttons) return true;
    if ((leftTrigger - o.leftTrigger).abs() > 40) return true;
    if ((rightTrigger - o.rightTrigger).abs() > 40) return true;
    for (var i = 0; i < sticks.length; i++) {
      if ((sticks[i] - o.sticks[i]).abs() > 8000) return true;
    }
    return false;
  }
}

/// Programs that count as "nothing else going on": the desktop, game
/// launchers and Xbox's full screen mode. Anything else in front (a game,
/// a video player, a browser) holds the trailers back.
const launcherPrograms = {
  'explorer.exe',
  'xboxpcapp.exe', // Xbox app / Xbox full screen experience
  'xboxapp.exe',
  'gamebar.exe',
  'applicationframehost.exe',
  'steam.exe', // Big Picture
  'steamwebhelper.exe',
  'playnite.fullscreenapp.exe',
  'playnite.desktopapp.exe',
  'lockapp.exe',
  'searchhost.exe',
  'shellexperiencehost.exe',
  'startmenuexperiencehost.exe',
  'trailersaver.exe',
};

/// Parts of a program's path that mark a launcher or the Xbox shell.
const launcherPathParts = [
  'winhanced',
  r'\microsoft.gamingapp', // the Xbox app package (Xbox full screen experience)
  r'\microsoft.xboxapp',
  'playnite',
  'armoury', // ASUS Armoury Crate (ROG Ally overlay)
  'legion space',
];

/// [exe]: full path (or just the file name) of the program in front.
bool isLauncher(String? exe) {
  if (exe == null || exe.isEmpty) return true; // no window in front
  final p = exe.toLowerCase().replaceAll('/', r'\');
  if (p.contains(r'\xboxgames\')) return false; // Game Pass games live here
  final name = p.substring(p.lastIndexOf(r'\') + 1);
  if (launcherPrograms.contains(name)) return true;
  return launcherPathParts.any(p.contains);
}

/// Decides when to start, once per idle period.
class IdleTrigger {
  bool _armed = true;

  /// [idle]: time since the last keyboard, mouse or controller input.
  /// Returns true when the trailers should start now. After a start it
  /// waits for new input before it can fire again.
  bool check({required Duration idle, required Duration after, required bool launcherInFront}) {
    if (idle < after) {
      _armed = true;
      return false;
    }
    if (!_armed || !launcherInFront) return false;
    _armed = false;
    return true;
  }
}
