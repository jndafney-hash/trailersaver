import 'package:flutter/services.dart';
import 'package:gamepads/gamepads.dart';

/// What the user asked the player to do, whatever device it came from.
enum PlayerCommand { launch, next, previous, favorite, exit }

/// Keyboard and controller bindings for the player, in one place.
///
/// | Input                                   | Command  |
/// |-----------------------------------------|----------|
/// | Enter, controller A                     | launch   |
/// | Right arrow, D-pad/left stick right, RB | next     |
/// | Left arrow, D-pad/left stick left, LB   | previous |
/// | F, controller Y                         | favorite |
/// | D-pad up/down, other sticks, triggers   | ignored  |
/// | Any other key or controller button      | exit     |
abstract final class PlayerInput {
  static final _launchKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
    LogicalKeyboardKey.select, // Android TV / handheld D-pad centre
  };
  static final _nextKeys = {LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.gameButtonRight1};
  static final _previousKeys = {LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.gameButtonLeft1};
  static final _favoriteKeys = {LogicalKeyboardKey.keyF, LogicalKeyboardKey.gameButtonY};
  static final _ignoredKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    // Android handhelds send these as keys too.
    LogicalKeyboardKey.gameButtonLeft2,
    LogicalKeyboardKey.gameButtonRight2,
    LogicalKeyboardKey.gameButtonThumbLeft,
    LogicalKeyboardKey.gameButtonThumbRight,
  };

  /// Null means "ignore this key".
  static PlayerCommand? forKey(LogicalKeyboardKey key) {
    if (_launchKeys.contains(key)) return PlayerCommand.launch;
    if (_nextKeys.contains(key)) return PlayerCommand.next;
    if (_previousKeys.contains(key)) return PlayerCommand.previous;
    if (_favoriteKeys.contains(key)) return PlayerCommand.favorite;
    if (_ignoredKeys.contains(key)) return null;
    return PlayerCommand.exit;
  }

  /// Left stick pushed left/right browses; other sticks and directions are
  /// ignored (drift, picking the controller up).
  static PlayerCommand? forStick(GamepadAxis axis, double value) => axis == GamepadAxis.leftStickX
      ? (value > 0 ? PlayerCommand.next : PlayerCommand.previous)
      : null;

  /// Null means "ignore this button".
  static PlayerCommand? forButton(GamepadButton button) => switch (button) {
    GamepadButton.a => PlayerCommand.launch,
    GamepadButton.dpadRight || GamepadButton.rightBumper => PlayerCommand.next,
    GamepadButton.dpadLeft || GamepadButton.leftBumper => PlayerCommand.previous,
    GamepadButton.y => PlayerCommand.favorite,
    // Easy to brush by accident while picking the controller up.
    GamepadButton.dpadUp ||
    GamepadButton.dpadDown ||
    GamepadButton.leftTrigger ||
    GamepadButton.rightTrigger ||
    GamepadButton.leftStick ||
    GamepadButton.rightStick => null,
    _ => PlayerCommand.exit,
  };
}
