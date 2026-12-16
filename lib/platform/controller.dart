import 'dart:async';

import 'package:gamepads/gamepads.dart';

import '../core/log.dart';
import '../services/player_input.dart';

/// Turns game controller button presses into [PlayerCommand]s.
///
/// Uses the `gamepads` plugin (XInput on Windows, InputDevice on Android).
/// Only presses count, not releases, and analog sticks are ignored so a
/// drifting stick can't stop the screensaver.
class ControllerInput {
  static Stream<PlayerCommand> commands() {
    final pressed = <(String, GamepadButton)>{};
    final controller = StreamController<PlayerCommand>();
    StreamSubscription<NormalizedGamepadEvent>? sub;
    controller.onListen = () {
      try {
        sub = Gamepads.normalizedEvents.listen((event) {
          final button = event.button;
          if (button == null) return;
          final id = (event.gamepadId, button);
          if (event.value >= 0.5) {
            if (!pressed.add(id)) return; // still held: no auto-repeat
            final command = PlayerInput.forButton(button);
            if (command != null) controller.add(command);
          } else {
            pressed.remove(id);
          }
        }, onError: (Object e) => log('Controller input error', error: e));
      } catch (e) {
        // No controller support on this platform/build: keyboard still works.
        log('Controller input unavailable', error: e);
      }
    };
    controller.onCancel = () => sub?.cancel();
    return controller.stream;
  }
}
