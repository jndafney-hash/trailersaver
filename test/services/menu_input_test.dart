import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamepads/gamepads.dart';
import 'package:trailersaver/platform/monitors.dart';
import 'package:trailersaver/services/menu_input.dart';

void main() {
  test('controller buttons and stick map to menu keys', () {
    expect(MenuInput.forButton(GamepadButton.dpadDown), MenuCommand.down);
    expect(MenuInput.forButton(GamepadButton.a), MenuCommand.activate);
    expect(MenuInput.forButton(GamepadButton.b), MenuCommand.back);
    expect(MenuInput.forButton(GamepadButton.start), MenuCommand.start);
    expect(MenuInput.forButton(GamepadButton.y), MenuCommand.actions);
    expect(MenuInput.keyFor(MenuCommand.actions)!.$2, LogicalKeyboardKey.contextMenu);
    expect(MenuInput.forButton(GamepadButton.leftTrigger), isNull);
    expect(MenuInput.forButton(GamepadButton.rightBumper), MenuCommand.nextSection);
    expect(MenuInput.keyFor(MenuCommand.nextSection), isNull);
    expect(MenuInput.forStick(GamepadAxis.leftStickY, 0.9), MenuCommand.up);
    expect(MenuInput.forStick(GamepadAxis.leftStickX, -0.9), MenuCommand.left);
    expect(MenuInput.keyFor(MenuCommand.activate)!.$2, LogicalKeyboardKey.enter);
    expect(MenuInput.keyFor(MenuCommand.back)!.$2, LogicalKeyboardKey.escape);
    expect(MenuInput.repeats(MenuCommand.down), isTrue);
    expect(MenuInput.repeats(MenuCommand.activate), isFalse);
  });

  test('monitor choice falls back to the main monitor', () {
    const main = Monitor(id: 'A', primary: true, bounds: Rect.fromLTWH(0, 0, 100, 100));
    const side = Monitor(id: 'B', primary: false, bounds: Rect.fromLTWH(100, 0, 100, 100));
    expect(Monitors.pick([main, side], []), [main]);
    expect(Monitors.pick([main, side], ['B']), [side]);
    expect(Monitors.pick([main, side], ['A', 'B']), [main, side]);
    expect(Monitors.pick([main, side], ['unplugged']), [main]);
  });
}
