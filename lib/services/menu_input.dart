import 'package:flutter/services.dart';
import 'package:gamepads/gamepads.dart';

/// What a controller does in menus (settings, dialogs).
enum MenuCommand {
  up,
  down,
  left,
  right,
  activate,
  back,
  actions,
  start,
  previousSection,
  nextSection,
}

/// Controller bindings for menus, in one place.
///
/// | Input                     | Command                         |
/// |---------------------------|---------------------------------|
/// | D-pad, left stick         | move between items              |
/// | A                         | press / toggle (like Enter)     |
/// | B                         | back / close (like Esc)         |
/// | Y                         | actions for the selection (like the Menu key) |
/// | Start (☰)                 | start trailers                  |
/// | LB / RB                   | previous / next section or group|
abstract final class MenuInput {
  static MenuCommand? forButton(GamepadButton button) => switch (button) {
    GamepadButton.dpadUp => MenuCommand.up,
    GamepadButton.dpadDown => MenuCommand.down,
    GamepadButton.dpadLeft => MenuCommand.left,
    GamepadButton.dpadRight => MenuCommand.right,
    GamepadButton.a => MenuCommand.activate,
    GamepadButton.b => MenuCommand.back,
    GamepadButton.y => MenuCommand.actions,
    GamepadButton.start => MenuCommand.start,
    GamepadButton.leftBumper => MenuCommand.previousSection,
    GamepadButton.rightBumper => MenuCommand.nextSection,
    _ => null,
  };

  /// Left stick as a D-pad. [value] is -1..1 (Y: 1 = up).
  static MenuCommand? forStick(GamepadAxis axis, double value) => switch (axis) {
    GamepadAxis.leftStickX => value > 0 ? MenuCommand.right : MenuCommand.left,
    GamepadAxis.leftStickY => value > 0 ? MenuCommand.up : MenuCommand.down,
    _ => null,
  };

  static bool repeats(MenuCommand c) =>
      c == MenuCommand.up ||
      c == MenuCommand.down ||
      c == MenuCommand.left ||
      c == MenuCommand.right;

  /// The keyboard key each command stands in for (null: handled by the app).
  static (PhysicalKeyboardKey, LogicalKeyboardKey)? keyFor(MenuCommand c) => switch (c) {
    MenuCommand.up => (PhysicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp),
    MenuCommand.down => (PhysicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown),
    MenuCommand.left => (PhysicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowLeft),
    MenuCommand.right => (PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight),
    MenuCommand.activate => (PhysicalKeyboardKey.enter, LogicalKeyboardKey.enter),
    MenuCommand.back => (PhysicalKeyboardKey.escape, LogicalKeyboardKey.escape),
    MenuCommand.actions => (PhysicalKeyboardKey.contextMenu, LogicalKeyboardKey.contextMenu),
    MenuCommand.start || MenuCommand.previousSection || MenuCommand.nextSection => null,
  };
}
