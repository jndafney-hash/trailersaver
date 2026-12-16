/// Whether a game is installed on this machine.
enum InstallState {
  installed,
  notInstalled,

  /// The source couldn't tell (e.g. Steam not found on this PC). Treated as
  /// installed when Discovery Mode is off, so nothing disappears by mistake.
  unknown,
}
