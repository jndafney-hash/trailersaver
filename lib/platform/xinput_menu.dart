import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../core/log.dart';
import '../services/app_log.dart';
import '../services/menu_input.dart';
import 'window.dart';

/// Menu input read straight from XInput, the same way App Shortcuts does it
/// (its `Pad` class, which works reliably in Xbox mode): every 15 ms each
/// controller's state is read and turned into presses, with repeat for
/// held directions. Nothing counts until all buttons have been let go once
/// (the press that opened the menu is not for it), and only while
/// TrailerSaver is the window in front, since every program sees the
/// controller.
class XInputMenu {
  static const _stickOn = 16000, _firstRepeat = 400, _nextRepeat = 90;

  /// Null where XInput isn't available (not Windows, or no xinput DLL).
  static Stream<MenuCommand>? stream() {
    if (!Platform.isWindows) return null;
    final int Function(int, Pointer<Uint8>) getState;
    try {
      getState = _open();
    } catch (e) {
      log('XInput not available', error: e);
      return null;
    }
    final controller = StreamController<MenuCommand>();
    Timer? timer;
    final state = calloc<Uint8>(16);
    final retryAt = List.filled(4, 0);
    final clock = Stopwatch()..start();
    var waiting = true, before = 0, repeatAt = 0, logged = false, notedBehind = false;
    MenuCommand? held;

    MenuCommand? direction(int b, int x, int y) {
      if (b & 0x1 != 0) return MenuCommand.up;
      if (b & 0x2 != 0) return MenuCommand.down;
      if (b & 0x4 != 0) return MenuCommand.left;
      if (b & 0x8 != 0) return MenuCommand.right;
      if (b & 0x100 != 0) return MenuCommand.previousSection;
      if (b & 0x200 != 0) return MenuCommand.nextSection;
      if (x.abs() < _stickOn && y.abs() < _stickOn) return null;
      if (x.abs() > y.abs()) return x > 0 ? MenuCommand.right : MenuCommand.left;
      return y > 0 ? MenuCommand.up : MenuCommand.down;
    }

    const masks = [0x1000, 0x2000, 0x4000, 0x8000, 0x10];
    const buttons = [
      MenuCommand.activate,
      MenuCommand.back,
      MenuCommand.x,
      MenuCommand.y,
      MenuCommand.start,
    ];

    void tick() {
      final now = clock.elapsedMilliseconds;
      var pressedNow = 0, x = 0, y = 0, any = false;
      for (var i = 0; i < 4; i++) {
        if (now < retryAt[i]) continue;
        // Asking for a controller that isn't there is slow: only look for
        // new ones now and then.
        if (getState(i, state) != 0) {
          retryAt[i] = now + 2000;
          continue;
        }
        any = true;
        final data = ByteData.sublistView(state.asTypedList(16));
        pressedNow |= data.getUint16(4, Endian.little);
        final lx = data.getInt16(8, Endian.little), ly = data.getInt16(10, Endian.little);
        if (lx.abs() > x.abs()) x = lx;
        if (ly.abs() > y.abs()) y = ly;
      }
      if (any && !logged) {
        logged = true;
        AppLog.note('Menu: controller found (XInput)');
      }
      // Only while we're in front; coming back, wait for a clean press.
      if (!AppWindow.isInFront()) {
        if (pressedNow != 0 && !notedBehind) {
          notedBehind = true;
          AppLog.note('Menu: controller pressed while TrailerSaver isn\'t in front (ignored)');
        }
        waiting = true;
        return;
      }
      final d = direction(pressedNow, x, y);
      if (waiting) {
        if (pressedNow == 0 && d == null) waiting = false;
        return;
      }
      final pressed = pressedNow & ~before;
      before = pressedNow;
      for (var i = 0; i < masks.length; i++) {
        if (pressed & masks[i] != 0) {
          controller.add(buttons[i]);
          return;
        }
      }
      if (d != held) {
        held = d;
        repeatAt = now + _firstRepeat;
        if (d != null) controller.add(d);
        return;
      }
      if (d == null || now < repeatAt) return;
      repeatAt = now + _nextRepeat;
      controller.add(d);
    }

    controller.onListen = () {
      waiting = true;
      timer = Timer.periodic(const Duration(milliseconds: 15), (_) {
        try {
          tick();
        } catch (e) {
          log('XInput read failed', error: e);
        }
      });
    };
    controller.onCancel = () {
      timer?.cancel();
      calloc.free(state);
    };
    return controller.stream;
  }

  static int Function(int, Pointer<Uint8>) _open() {
    for (final name in ['xinput1_4.dll', 'xinput1_3.dll', 'xinput9_1_0.dll']) {
      try {
        final lib = DynamicLibrary.open(name);
        return lib.lookupFunction<
          Uint32 Function(Uint32, Pointer<Uint8>),
          int Function(int, Pointer<Uint8>)
        >('XInputGetState');
      } catch (_) {}
    }
    throw StateError('no XInput DLL');
  }
}
