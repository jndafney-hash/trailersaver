import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamepads/gamepads.dart';
import 'package:trailersaver/services/player_input.dart';

void main() {
  test('keyboard bindings', () {
    expect(PlayerInput.forKey(LogicalKeyboardKey.enter), PlayerCommand.launch);
    expect(PlayerInput.forKey(LogicalKeyboardKey.numpadEnter), PlayerCommand.launch);
    expect(PlayerInput.forKey(LogicalKeyboardKey.gameButtonA), PlayerCommand.launch);
    expect(PlayerInput.forKey(LogicalKeyboardKey.arrowRight), PlayerCommand.next);
    expect(PlayerInput.forKey(LogicalKeyboardKey.arrowLeft), PlayerCommand.previous);
    expect(PlayerInput.forKey(LogicalKeyboardKey.arrowUp), PlayerCommand.modePrevious);
    expect(PlayerInput.forKey(LogicalKeyboardKey.escape), PlayerCommand.exit);
    expect(PlayerInput.forKey(LogicalKeyboardKey.keyQ), PlayerCommand.exit);
    expect(PlayerInput.forKey(LogicalKeyboardKey.keyF), PlayerCommand.favorite);
  });

  test('controller bindings', () {
    expect(PlayerInput.forButton(GamepadButton.a), PlayerCommand.launch);
    expect(PlayerInput.forButton(GamepadButton.dpadRight), PlayerCommand.next);
    expect(PlayerInput.forButton(GamepadButton.rightBumper), PlayerCommand.next);
    expect(PlayerInput.forButton(GamepadButton.dpadLeft), PlayerCommand.previous);
    expect(PlayerInput.forButton(GamepadButton.leftBumper), PlayerCommand.previous);
    expect(PlayerInput.forButton(GamepadButton.dpadUp), PlayerCommand.modePrevious);
    expect(PlayerInput.forButton(GamepadButton.dpadDown), PlayerCommand.modeNext);
    expect(PlayerInput.forButton(GamepadButton.leftTrigger), isNull);
    expect(PlayerInput.forButton(GamepadButton.y), PlayerCommand.favorite);
    expect(PlayerInput.forButton(GamepadButton.b), PlayerCommand.exit);
    expect(PlayerInput.forButton(GamepadButton.start), PlayerCommand.exit);
  });

  test('left stick left/right browses, right stick is ignored', () {
    expect(PlayerInput.forStick(GamepadAxis.leftStickX, 0.9), PlayerCommand.next);
    expect(PlayerInput.forStick(GamepadAxis.leftStickX, -0.9), PlayerCommand.previous);
    expect(PlayerInput.forStick(GamepadAxis.rightStickX, 0.9), isNull);
    expect(PlayerInput.forStick(GamepadAxis.leftStickY, 0.9), isNull);
  });
}
