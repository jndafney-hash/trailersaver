import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/controller.dart';
import '../services/menu_input.dart';

/// Lets a game controller drive the menus below it: the D-pad and left
/// stick act as arrow keys, A as Enter and B as Esc, so every button,
/// switch, slider, list and dialog works exactly as it does with a
/// keyboard. Start (☰) calls [onStart].
class ControllerNavigation extends StatefulWidget {
  final Widget child;
  final VoidCallback? onStart;

  /// Where commands come from; the real controller unless a test says otherwise.
  final Stream<MenuCommand>? commands;
  const ControllerNavigation({super.key, required this.child, this.onStart, this.commands});

  @override
  State<ControllerNavigation> createState() => _ControllerNavigationState();
}

class _ControllerNavigationState extends State<ControllerNavigation> {
  StreamSubscription<MenuCommand>? _sub;
  final _clock = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    _sub = (widget.commands ?? ControllerInput.menu()).listen(_onCommand);
    // Android already turns controller buttons into keys; Start is the one
    // Flutter doesn't act on by itself.
    if (Platform.isAndroid) HardwareKeyboard.instance.addHandler(_onKey);
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.gameButtonStart) {
      widget.onStart?.call();
      return true;
    }
    return false;
  }

  void _onCommand(MenuCommand command) {
    if (command == MenuCommand.start) {
      widget.onStart?.call();
      return;
    }
    // Android already turns controller buttons into key presses for
    // Flutter (D-pad = arrows, A = select, B = back); doing it again here
    // would move twice.
    if (Platform.isAndroid) return;
    final focus = FocusManager.instance.primaryFocus;
    final nothingFocused = focus == null || focus is FocusScopeNode;
    if (nothingFocused && MenuInput.repeats(command)) {
      // First press: just put the highlight on the first item.
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      (focus ?? FocusManager.instance.rootScope).nextFocus();
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
      return;
    }
    final key = MenuInput.keyFor(command);
    if (key == null) return;
    // Steam Input and Xbox mode can also turn the controller into keyboard
    // keys: if that key just arrived, it has already done the job.
    final now = _clock.elapsed;
    final typed = _lastTyped[key.$2];
    if (typed != null && now - typed < _sameInput) return;
    _lastFromPad[key.$2] = now;
    // In a text box, up/down would move the cursor: leave the box instead.
    final inText =
        focus?.context?.findAncestorWidgetOfExactType<EditableText>() != null ||
        focus?.context?.widget is EditableText;
    if (inText && (command == MenuCommand.up || command == MenuCommand.down)) {
      command == MenuCommand.down ? focus!.nextFocus() : focus!.previousFocus();
      return;
    }
    _tap(key.$1, key.$2);
  }

  /// Inputs closer together than this are one press seen twice.
  static const _sameInput = Duration(milliseconds: 350);
  final _lastFromPad = <LogicalKeyboardKey, Duration>{};
  final _lastTyped = <LogicalKeyboardKey, Duration>{};

  /// Real (not synthesized) key presses reaching the menu: drop the ones the
  /// controller just did.
  KeyEventResult _onRealKey(FocusNode node, KeyEvent event) {
    if (event.synthesized || event is KeyUpEvent) return KeyEventResult.ignored;
    final now = _clock.elapsed;
    final pad = _lastFromPad[event.logicalKey];
    if (pad != null && now - pad < _sameInput) return KeyEventResult.handled;
    _lastTyped[event.logicalKey] = now;
    return KeyEventResult.ignored;
  }

  /// Sends a key press + release through Flutter as if typed. Uses the
  /// same entry point the engine uses for real keys (deprecated for apps
  /// listening to keys, but it's the only way to feed one in).
  void _tap(PhysicalKeyboardKey physical, LogicalKeyboardKey logical) {
    // ignore: deprecated_member_use
    final manager = ServicesBinding.instance.keyEventManager;
    for (final type in [ui.KeyEventType.down, ui.KeyEventType.up]) {
      // ignore: deprecated_member_use
      manager.handleKeyData(
        ui.KeyData(
          timeStamp: _clock.elapsed,
          type: type,
          physical: physical.usbHidUsage,
          logical: logical.keyId,
          character: null,
          synthesized: true,
        ),
      );
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onRealKey,
    child: widget.child,
  );
}
