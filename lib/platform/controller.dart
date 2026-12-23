import 'dart:async';

import 'package:gamepads/gamepads.dart';

import '../core/log.dart';
import '../services/menu_input.dart';
import '../services/app_log.dart';
import '../services/player_input.dart';
import 'xinput_menu.dart';

/// Turns game controller button presses into [PlayerCommand]s.
///
/// Uses the `gamepads` plugin (XInput on Windows, InputDevice on Android).
/// Only presses count, not releases, and analog sticks are ignored so a
/// drifting stick can't stop the screensaver.
class ControllerInput {
  static Stream<PlayerCommand> commands() {
    final pressed = <(String, GamepadButton)>{};
    final stick = <(String, GamepadAxis)>{};
    final controller = StreamController<PlayerCommand>();
    StreamSubscription<NormalizedGamepadEvent>? sub;
    Timer? pendingExit;
    controller.onListen = () {
      try {
        sub = Gamepads.normalizedEvents.listen((event) {
          final axis = event.axis;
          if (axis != null) {
            // Left stick left/right browses like the D-pad: a clear push
            // counts once; small drift never does.
            final c = PlayerInput.forStick(axis, event.value);
            final id = (event.gamepadId, axis);
            if (c != null && event.value.abs() >= 0.7) {
              if (stick.add(id)) controller.add(c);
            } else if (event.value.abs() < 0.3) {
              stick.remove(id);
            }
            return;
          }
          final button = event.button;
          if (button == null) return;
          final id = (event.gamepadId, button);
          if (event.value >= 0.5) {
            if (!pressed.add(id)) return; // still held: no auto-repeat
            // View + Menu held together (on any controller): settings.
            if (PlayerInput.settingsCombo.contains(button) &&
                PlayerInput.settingsCombo.every((b) => pressed.any((p) => p.$2 == b))) {
              AppLog.note('Controller View + Menu: settings');
              pendingExit?.cancel();
              controller.add(PlayerCommand.settings);
              return;
            }
            final command = PlayerInput.forButton(button);
            if (command == null) return;
            if (command == PlayerCommand.exit) {
              // Some setups (Xbox mode, Winhanced, Steam Input) report one
              // press as two controllers with different buttons. Wait a
              // moment: if the same press also means play/next/..., that wins.
              AppLog.note('Controller button ${button.name} (${event.gamepadId}): stop?');
              pendingExit?.cancel();
              // View/Menu wait longer: the other half of the settings
              // combo may be on its way.
              final wait = PlayerInput.settingsCombo.contains(button) ? 600 : 250;
              pendingExit = Timer(Duration(milliseconds: wait), () {
                if (!controller.isClosed) controller.add(PlayerCommand.exit);
              });
              return;
            }
            if (pendingExit?.isActive ?? false) {
              AppLog.note('Controller button ${button.name}: ${command.name} wins over stop');
              pendingExit?.cancel();
            }
            controller.add(command);
          } else {
            pressed.remove(id);
          }
        }, onError: (Object e) => log('Controller input error', error: e));
      } catch (e) {
        // No controller support on this platform/build: keyboard still works.
        log('Controller input unavailable', error: e);
      }
    };
    controller.onCancel = () {
      pendingExit?.cancel();
      sub?.cancel();
    };
    return controller.stream;
  }

  /// Controller input for menus. Directions repeat while held (like a
  /// keyboard), and the left stick works as a D-pad.
  static Stream<MenuCommand> menu() {
    // Windows: read XInput directly, like App Shortcuts (works in Xbox
    // mode); the plugin's events are the fallback.
    final xinput = XInputMenu.stream();
    if (xinput != null) return xinput;
    const firstRepeat = Duration(milliseconds: 400);
    const repeatEvery = Duration(milliseconds: 110);
    final held = <Object, (MenuCommand, Timer?)>{};
    final controller = StreamController<MenuCommand>();
    StreamSubscription<NormalizedGamepadEvent>? sub;

    void press(Object id, MenuCommand c) {
      if (held.containsKey(id)) return;
      controller.add(c);
      Timer? timer;
      if (MenuInput.repeats(c)) {
        timer = Timer(firstRepeat, () {
          var count = 0;
          held[id] = (
            c,
            Timer.periodic(repeatEvery, (t) {
              // If the "let go" never arrives (e.g. the window lost focus),
              // don't keep scrolling forever.
              if (++count > 60) return t.cancel();
              controller.add(c);
            }),
          );
        });
      }
      held[id] = (c, timer);
    }

    void release(Object id) => held.remove(id)?.$2?.cancel();

    controller.onListen = () {
      try {
        sub = Gamepads.normalizedEvents.listen((event) {
          final button = event.button;
          final axis = event.axis;
          if (button != null) {
            final id = (event.gamepadId, button);
            final c = MenuInput.forButton(button);
            if (c == null) return;
            event.value >= 0.5 ? press(id, c) : release(id);
          } else if (axis != null) {
            // Past 0.6 counts as pushed; back under 0.3 as let go.
            final id = (event.gamepadId, axis);
            final c = MenuInput.forStick(axis, event.value);
            if (c == null) return;
            if (event.value.abs() >= 0.6) {
              final current = held[id]?.$1;
              if (current != null && current != c) release(id);
              press(id, c);
            } else if (event.value.abs() < 0.3) {
              release(id);
            }
          }
        }, onError: (Object e) => log('Controller input error', error: e));
      } catch (e) {
        log('Controller input unavailable', error: e);
      }
    };
    controller.onCancel = () {
      for (final h in held.values) {
        h.$2?.cancel();
      }
      held.clear();
      return sub?.cancel();
    };
    return controller.stream;
  }
}
