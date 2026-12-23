import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/controller.dart';
import '../platform/window.dart';
import '../services/menu_input.dart';

/// Lets a game controller drive the menus below it: A acts as Enter and B
/// as Esc, left/right as arrow keys (sliders, choices), so every button,
/// switch, slider, list and dialog works as it does with a keyboard.
///
/// Up/down go to the previous/next item in reading order (top to bottom,
/// left to right) instead of searching by position, which could get stuck
/// part-way down a page. At the last item, down first scrolls the rest of
/// the page into view, then wraps to the top. LB/RB jump between settings
/// sections ([MenuSections]). Start (☰) calls [onStart].
/// The focus nodes of settings section headers, for LB/RB.
abstract final class MenuSections {
  static final Set<FocusNode> headers = {};
}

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
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  /// A tap or click: back to normal (no outline) until the next button.
  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    }
  }

  /// Controller in use: always show which item is selected.
  void _showHighlight() =>
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;

  /// Nothing selected yet: select the first item. True if it did.
  bool _focusFirstIfNone() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && focus is! FocusScopeNode) return false;
    (focus ?? FocusManager.instance.rootScope).nextFocus();
    return true;
  }

  /// Up/down: previous/next item in reading order; never stuck.
  void _moveVertical(bool down) {
    _showHighlight();
    if (_focusFirstIfNone()) return;
    final focus = FocusManager.instance.primaryFocus!;
    final context = focus.context;
    if (context == null) return;
    final policy = FocusTraversalGroup.maybeOf(context) ?? ReadingOrderTraversalPolicy();
    final atEdge = down
        ? policy.findLastFocus(focus, ignoreCurrentFocus: true) == focus
        : policy.findFirstFocus(focus, ignoreCurrentFocus: true) == focus;
    if (atEdge && _scrollFurther(context, down)) return;
    down ? focus.nextFocus() : focus.previousFocus();
  }

  /// Scrolls the page holding [context] a screenful towards its end (or
  /// start). False if it is already there.
  bool _scrollFurther(BuildContext context, bool down) {
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null) return false;
    final target = (position.pixels + (down ? 1 : -1) * position.viewportDimension * 0.8).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < 1) return false;
    position.animateTo(target, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    return true;
  }

  /// LB/RB: the previous/next section header.
  void _jumpSection(bool forward) {
    _showHighlight();
    final headers =
        MenuSections.headers
            .where(
              (n) =>
                  n.context != null &&
                  n.canRequestFocus &&
                  // Only the screen in front (not a page covered by another).
                  (ModalRoute.of(n.context!)?.isCurrent ?? true),
            )
            .toList()
          ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
    if (headers.isEmpty) return;
    final focus = FocusManager.instance.primaryFocus;
    final y = focus == null || focus is FocusScopeNode || focus.context == null
        ? null
        : focus.rect.top;
    final FocusNode? target;
    if (y == null) {
      target = forward ? headers.first : headers.last;
    } else if (forward) {
      target = headers.where((h) => h.rect.top > y + 1).firstOrNull;
    } else {
      target = headers.where((h) => h.rect.top < y - 1).lastOrNull;
    }
    if (target == null) return;
    target.requestFocus();
    Scrollable.ensureVisible(
      target.context!,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.gameButtonStart) {
      widget.onStart?.call();
      return true;
    }
    return false;
  }

  void _onCommand(MenuCommand command) {
    // Windows only passes controller input to the window in front: make
    // sure that is us (e.g. after Winhanced or another app took it).
    unawaited(AppWindow.focusIfBehind());
    if (command == MenuCommand.start) {
      widget.onStart?.call();
      return;
    }
    if (command == MenuCommand.previousSection || command == MenuCommand.nextSection) {
      _jumpSection(command == MenuCommand.nextSection);
      return;
    }
    // Android already turns controller buttons into key presses for
    // Flutter (D-pad = arrows, A = select, B = back); doing it again here
    // would move twice.
    if (Platform.isAndroid) return;
    final key = MenuInput.keyFor(command);
    if (key == null) return;
    // Steam Input and Xbox mode can also turn the controller into keyboard
    // keys: if that key just arrived, it has already done the job.
    final now = _clock.elapsed;
    final typed = _lastTyped[key.$2];
    if (typed != null && now - typed < _sameInput) return;
    _lastFromPad[key.$2] = now;
    if (command == MenuCommand.up || command == MenuCommand.down) {
      _moveVertical(command == MenuCommand.down);
      return;
    }
    _showHighlight();
    if (MenuInput.repeats(command) && _focusFirstIfNone()) return;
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
    // Arrow keys (a keyboard, or a controller turned into keys by Steam
    // Input / Xbox mode): same up/down as the controller. Text boxes and
    // open menus handle their own keys before they get here.
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _moveVertical(key == LogicalKeyboardKey.arrowDown);
      return KeyEventResult.handled;
    }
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
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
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
