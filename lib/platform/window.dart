import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:ffi/ffi.dart';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../services/app_log.dart';
import 'android_bridge.dart';
import 'monitors.dart';

/// Window control. Desktop uses window_manager; Android has no windows, so
/// it uses system UI modes instead. Keep all platform checks in this file.
class AppWindow {
  static bool get _isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// [screensaver]: started by Windows as a screensaver (or as an extra
  /// monitor's player), so open straight into fullscreen, above everything,
  /// with no taskbar button. [monitorId]: the monitor to open on.
  /// [takeFocus]: false for extra monitors, so keys keep going to the main one.
  static Future<void> init({
    bool screensaver = false,
    String? monitorId,
    bool takeFocus = true,
  }) async {
    if (_isDesktop) {
      await windowManager.ensureInitialized();
      if (Platform.isWindows) _rememberPrevious();
      final moveFirst = screensaver && monitorId != null;
      await windowManager.waitUntilReadyToShow(
        WindowOptions(
          title: 'TrailerSaver',
          backgroundColor: const Color(0xFF000000),
          // Not fullscreen yet, even as a screensaver: going fullscreen
          // later (like the Play button does) is what reliably shows the
          // picture. Fullscreen from the start left it black.
          fullScreen: false,
          alwaysOnTop: screensaver,
          skipTaskbar: screensaver,
          // No title bar over the trailers.
          titleBarStyle: screensaver ? TitleBarStyle.hidden : TitleBarStyle.normal,
        ),
        () async {
          if (moveFirst) {
            final monitor = (await Monitors.all()).where((m) => m.id == monitorId).firstOrNull;
            if (monitor != null) await _moveTo(monitor);
            await windowManager.setFullScreen(true);
          }
          // No maximize first: starting maximized left the picture offset
          // (off-centre, grey edge) after going fullscreen. Same path as the
          // Play button now: normal window, then fullscreen.
          await windowManager.show();
          if (takeFocus) await focus();
        },
      );
    }
  }

  static Rect? _boundsBeforeFullScreen;
  static Timer? _fitTimer;
  static int _misfits = 0;
  static int _refits = 0;
  static int _checks = 0;

  /// While fullscreen on Windows: if the picture inside the window ends up
  /// smaller than the window (seen after the display sleeps and wakes, the
  /// rest stays black), switch fullscreen off and on to make it fill again.
  static void _keepFilling(bool on) {
    _fitTimer?.cancel();
    _fitTimer = null;
    _misfits = 0;
    if (!on || !Platform.isWindows) return;
    _fitTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      try {
        final view = PlatformDispatcher.instance.views.firstOrNull;
        if (view == null) return;
        final bounds = await windowManager.getBounds();
        final have = view.physicalSize / view.devicePixelRatio;
        // Even a few pixels off shows as a grey edge and an off-centre picture.
        var small = have.width < bounds.width - 2 || have.height < bounds.height - 2;
        // Menus: the window itself must also cover the whole screen.
        final screen = _menuFill ? _screenSize(view.devicePixelRatio) : null;
        if (screen != null &&
            (bounds.width < screen.width - 2 || bounds.height < screen.height - 2)) {
          small = true;
        }
        if (_checks++ == 1) {
          AppLog.note(
            '${_menuFill ? 'Menu window' : 'Window'} check: '
            'screen ${screen == null ? '?' : '${screen.width.round()}x${screen.height.round()}'}, picture ${have.width.round()}x${have.height.round()}, window '
            '${bounds.width.round()}x${bounds.height.round()} at '
            '${bounds.left.round()},${bounds.top.round()}, '
            'fullscreen ${await windowManager.isFullScreen()}, '
            'visible ${await windowManager.isVisible()}, '
            'minimized ${await windowManager.isMinimized()}, '
            'in front ${await windowManager.isFocused()}',
          );
        }
        _misfits = small ? _misfits + 1 : 0;
        if (_misfits < 2 || _refits >= 5) return;
        _misfits = 0;
        _refits++;
        AppLog.note(
          'Picture ${have.width.round()}x${have.height.round()} inside a '
          '${bounds.width.round()}x${bounds.height.round()} window: refitting',
        );
        await windowManager.setFullScreen(false);
        await windowManager.setFullScreen(true);
      } catch (_) {}
    });
  }

  static bool _menuFill = false;

  /// The main screen's size in logical pixels (Windows), or null.
  static Size? _screenSize(double ratio) {
    try {
      final metrics = DynamicLibrary.open('user32.dll')
          .lookupFunction<Int32 Function(Int32), int Function(int)>('GetSystemMetrics');
      final w = metrics(0), h = metrics(1);
      if (w <= 0 || h <= 0) return null;
      return Size(w / ratio, h / ratio);
    } catch (_) {
      return null;
    }
  }

  /// Fullscreen (on [monitor] if given) or back to the normal window.
  static Future<void> setFullScreen(bool on, {Monitor? monitor}) async {
    _menuFill = false;
    keepAwake(on);
    if (_isDesktop) {
      if (on) {
        _boundsBeforeFullScreen = await windowManager.getBounds();
        if (monitor != null) await _moveTo(monitor);
        await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
        // Any edge the picture doesn't cover stays black, not grey.
        await windowManager.setBackgroundColor(const Color(0xFF000000));
        await windowManager.setAlwaysOnTop(true);
        await windowManager.setFullScreen(true);
        await windowManager.focus();
        _keepFilling(true);
      } else {
        _keepFilling(false);
        await windowManager.setFullScreen(false);
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
        await windowManager.setAlwaysOnTop(false);
        final before = _boundsBeforeFullScreen;
        if (before != null) await windowManager.setBounds(before);
      }
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
  }

  /// Keeps the screen on (and the PC awake) while trailers play; off lets
  /// it dim and sleep as usual (settings, or the play-time limit).
  static void keepAwake(bool on) {
    if (Platform.isAndroid) {
      AndroidBridge.keepScreenOn(on);
    } else if (Platform.isWindows) {
      try {
        final set = DynamicLibrary.open('kernel32.dll')
            .lookupFunction<Uint32 Function(Uint32), int Function(int)>('SetThreadExecutionState');
        const continuous = 0x80000000, system = 0x1, display = 0x2;
        set(on ? continuous | system | display : continuous);
      } catch (_) {}
    }
  }

  /// Takes the front if another window has it (Windows hands controller
  /// input only to the window in front). At most once every 2 s.
  static int _ownHwnd = 0;
  static int Function()? _foreground;

  /// Whether TrailerSaver's window is the one in front (Windows; elsewhere
  /// always true). Cheap enough to ask every few milliseconds.
  static bool isInFront() {
    if (!Platform.isWindows) return true;
    try {
      _foreground ??= DynamicLibrary.open('user32.dll')
          .lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
      if (_ownHwnd == 0) _ownHwnd = _ourWindow();
      if (_ownHwnd == 0) return true;
      return _foreground!() == _ownHwnd;
    } catch (_) {
      return true;
    }
  }

  /// The settings menus fill the screen, without Windows' title bar (Xbox
  /// mode on a handheld), and come to the front. Unlike trailers: not
  /// always on top, and the screen may sleep.
  static Future<void> menuFullScreen() async {
    if (!_isDesktop) return;
    try {
      keepAwake(false);
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
      await windowManager.setBackgroundColor(const Color(0xFF000000));
      await windowManager.setFullScreen(true);
      await windowManager.focus();
      if (Platform.isWindows) _forceForeground();
      // Like the trailers: check it really fills the screen, refit if not.
      _menuFill = true;
      _checks = 0;
      _refits = 0;
      _keepFilling(true);
    } catch (e) {
      AppLog.note('Could not fill the screen for the menu: $e');
    }
  }

  static Future<void> focusIfBehind() async {
    if (!Platform.isWindows) return;
    final now = DateTime.now();
    if (now.difference(_lastFocusCheck) < const Duration(seconds: 2)) return;
    _lastFocusCheck = now;
    try {
      if (!await windowManager.isFocused()) await focus();
    } catch (_) {}
  }

  static DateTime _lastFocusCheck = DateTime(2000);

  static Future<void> focus() async {
    if (!_isDesktop) return;
    await windowManager.focus();
    if (Platform.isWindows) _forceForeground();
  }

  /// Windows doesn't let a program started in the background (by the idle
  /// timer) take the screen from the app in front, e.g. Winhanced. Briefly
  /// joining that app's input queue makes Windows allow it.
  static void _forceForeground() {
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final findWindowEx = user32
          .lookupFunction<
            IntPtr Function(IntPtr, IntPtr, Pointer<Utf16>, Pointer<Utf16>),
            int Function(int, int, Pointer<Utf16>, Pointer<Utf16>)
          >('FindWindowExW');
      final threadOf = user32
          .lookupFunction<
            Uint32 Function(IntPtr, Pointer<Uint32>),
            int Function(int, Pointer<Uint32>)
          >('GetWindowThreadProcessId');
      final getForeground = user32.lookupFunction<IntPtr Function(), int Function()>(
        'GetForegroundWindow',
      );
      final attach = user32
          .lookupFunction<Int32 Function(Uint32, Uint32, Int32), int Function(int, int, int)>(
            'AttachThreadInput',
          );
      final setForeground = user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'SetForegroundWindow',
      );
      final bringToTop = user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'BringWindowToTop',
      );
      final currentThread = kernel32.lookupFunction<Uint32 Function(), int Function()>(
        'GetCurrentThreadId',
      );

      final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
      final pidOut = calloc<Uint32>();
      try {
        var hwnd = 0;
        while (true) {
          hwnd = findWindowEx(0, hwnd, cls, nullptr);
          if (hwnd == 0) return;
          threadOf(hwnd, pidOut);
          if (pidOut.value == pid) break;
        }
        final front = getForeground();
        if (front == hwnd) return;
        final frontThread = front == 0 ? 0 : threadOf(front, nullptr);
        final me = currentThread();
        final attached = frontThread != 0 && frontThread != me && attach(me, frontThread, 1) != 0;
        bringToTop(hwnd);
        setForeground(hwnd);
        if (attached) attach(me, frontThread, 0);
      } finally {
        calloc.free(cls);
        calloc.free(pidOut);
      }
    } catch (_) {}
  }

  // ── Handing the screen to what we launched ─────────────────────────────

  static Set<int> _windowsBefore = {};
  static final List<int> _enumerated = [];

  static int _collect(int hwnd, int _) {
    _enumerated.add(hwnd);
    return 1;
  }

  /// Windows can run a screensaver on its own separate desktop ("screen"):
  /// from there none of the user's windows can be seen or brought to the
  /// front. Then [_desktop] is the user's normal desktop, opened read-only,
  /// so the launched game's window can at least be noticed (0 = ours).
  static int _desktop = 0;

  /// Raw windows counted by the last listing, before any filtering (log).
  static int _rawCount = 0;

  /// Visible, titled top-level windows of other programs, front first, on
  /// [_desktop] (or our own desktop).
  static List<(int, String)> _otherWindows() {
    final user32 = DynamicLibrary.open('user32.dll');
    final enumDesktop = user32
        .lookupFunction<
          Int32 Function(IntPtr, Pointer<NativeFunction<Int32 Function(IntPtr, IntPtr)>>, IntPtr),
          int Function(int, Pointer<NativeFunction<Int32 Function(IntPtr, IntPtr)>>, int)
        >('EnumDesktopWindows');
    final visible = user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'IsWindowVisible',
    );
    final textLength = user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'GetWindowTextLengthW',
    );
    final text = user32
        .lookupFunction<
          Int32 Function(IntPtr, Pointer<Utf16>, Int32),
          int Function(int, Pointer<Utf16>, int)
        >('GetWindowTextW');
    final threadOf = user32
        .lookupFunction<
          Uint32 Function(IntPtr, Pointer<Uint32>),
          int Function(int, Pointer<Uint32>)
        >('GetWindowThreadProcessId');
    _enumerated.clear();
    enumDesktop(
      _desktop == 0 ? _ownDesktop() : _desktop,
      Pointer.fromFunction<Int32 Function(IntPtr, IntPtr)>(_collect, 0),
      0,
    );
    _rawCount = _enumerated.length;
    final out = <(int, String)>[];
    final pidOut = calloc<Uint32>();
    final buf = calloc<Uint16>(256).cast<Utf16>();
    try {
      for (final hwnd in _enumerated) {
        if (visible(hwnd) == 0 || textLength(hwnd) == 0) continue;
        threadOf(hwnd, pidOut);
        if (pidOut.value == pid) continue;
        text(hwnd, buf, 255);
        final title = buf.toDartString();
        if (title == 'Program Manager') continue;
        out.add((hwnd, title));
      }
    } finally {
      calloc.free(pidOut);
      calloc.free(buf);
    }
    return out;
  }

  /// The desktop TrailerSaver's window is on.
  static int _ownDesktop() {
    final user32 = DynamicLibrary.open('user32.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final threadDesktop = user32.lookupFunction<IntPtr Function(Uint32), int Function(int)>(
      'GetThreadDesktop',
    );
    final currentThread = kernel32.lookupFunction<Uint32 Function(), int Function()>(
      'GetCurrentThreadId',
    );
    return threadDesktop(currentThread());
  }

  /// A desktop's name ("Default" is the user's normal one).
  static String _desktopName(int desktop) {
    final user32 = DynamicLibrary.open('user32.dll');
    final info = user32
        .lookupFunction<
          Int32 Function(IntPtr, Int32, Pointer<Utf16>, Uint32, Pointer<Uint32>),
          int Function(int, int, Pointer<Utf16>, int, Pointer<Uint32>)
        >('GetUserObjectInformationW');
    const uoiName = 2;
    final buf = calloc<Uint16>(128).cast<Utf16>();
    final needed = calloc<Uint32>();
    try {
      return info(desktop, uoiName, buf, 256, needed) != 0 ? buf.toDartString() : '?';
    } finally {
      calloc.free(buf);
      calloc.free(needed);
    }
  }

  /// If we're on a separate desktop, opens the user's normal one to watch.
  static void _findUserDesktop() {
    if (_desktop != 0) return;
    final name = _desktopName(_ownDesktop());
    if (name.toLowerCase() == 'default') {
      AppLog.note('  On the normal desktop');
      return;
    }
    final user32 = DynamicLibrary.open('user32.dll');
    final open = user32
        .lookupFunction<
          IntPtr Function(Pointer<Utf16>, Uint32, Int32, Uint32),
          int Function(Pointer<Utf16>, int, int, int)
        >('OpenDesktopW');
    const readObjects = 0x0001, enumerate = 0x0040;
    final def = 'Default'.toNativeUtf16();
    try {
      _desktop = open(def, 0, 0, readObjects | enumerate);
    } finally {
      calloc.free(def);
    }
    AppLog.note(
      '  On a separate desktop ("$name"); '
      '${_desktop == 0 ? 'can\'t see the normal one' : 'watching the normal one'}',
    );
  }

  /// True when TrailerSaver is on its own desktop: the launched game
  /// appears on the user's normal one, which only comes back once
  /// TrailerSaver closes.
  static bool get _separateDesktop => _desktop != 0;

  /// Call right before launching: remembers which windows were already open,
  /// and (while TrailerSaver is in front) lets whatever starts next take the
  /// front itself, so a game doesn't open hidden behind other windows.
  static void noteWindowsBeforeLaunch() {
    if (!Platform.isWindows) return;
    try {
      _findUserDesktop();
    } catch (e) {
      AppLog.note('  Couldn\'t check the desktop: $e');
    }
    try {
      _windowsBefore = {for (final (h, _) in _otherWindows()) h};
      AppLog.note('  ${_windowsBefore.length} other windows open ($_rawCount in all)');
    } catch (e) {
      _windowsBefore = {};
      AppLog.note('  Couldn\'t list windows: $e');
    }
    try {
      const asfwAny = -1;
      DynamicLibrary.open('user32.dll').lookupFunction<Int32 Function(Uint32), int Function(int)>(
        'AllowSetForegroundWindow',
      )(asfwAny & 0xFFFFFFFF);
    } catch (_) {}
  }

  static (int, String)? _newWindow() =>
      _otherWindows().where((w) => !_windowsBefore.contains(w.$1)).firstOrNull;

  /// After a launch, before quitting: waits for a new window (the game,
  /// Steam's install dialog, a store page) while the trailer keeps playing,
  /// then hides ours and puts that one in front. Otherwise Windows hands the
  /// screen to whatever was behind TrailerSaver (in Xbox mode: Winhanced).
  ///
  /// If nothing shows within [visibleWait], TrailerSaver hides anyway (some
  /// games only appear once nothing covers the screen) and keeps watching,
  /// unseen, until [wait]: the game's window is then brought to the front.
  /// Returns how long the new window took to appear, or null if none was
  /// seen (only used to pace the launch screen's bar; changes nothing else).
  static Future<Duration?> handOverAfterLaunch({
    Duration wait = const Duration(seconds: 8),
    Duration? visibleWait,
    Future<void> Function()? beforeHide,
  }) async {
    if (_handedOver) return null;
    _handedOver = true;
    _stopWaiting = false;
    var stopped = false;
    Future<void> stop() async {
      if (stopped) return;
      stopped = true;
      try {
        await beforeHide?.call();
      } catch (_) {}
    }

    Future<void> hide() async {
      await stop();
      await windowManager.setAlwaysOnTop(false);
      await windowManager.hide();
    }

    try {
      if (!Platform.isWindows) return null;
      final start = DateTime.now();
      final shownUntil = start.add(visibleWait ?? wait);
      final until = start.add(wait);
      var hidden = false;
      var lastReport = start;
      (int, String)? target;
      while (!_stopWaiting) {
        target = _newWindow();
        if (target != null) break;
        final now = DateTime.now();
        if (!now.isBefore(until)) break;
        if (_separateDesktop && !now.isBefore(shownUntil)) {
          // Hiding wouldn't uncover the user's desktop: only closing does.
          _logWindows('  No game window after ${now.difference(start).inSeconds} s');
          AppLog.note('  Closing so the normal desktop (and the game) comes back');
          return null;
        }
        if (!hidden && !now.isBefore(shownUntil)) {
          _logWindows('  No game window after ${now.difference(start).inSeconds} s');
          AppLog.note('  Hiding TrailerSaver and still watching for it');
          await hide();
          hidden = true;
        } else if (now.difference(lastReport) > const Duration(seconds: 15)) {
          lastReport = now;
          AppLog.note('  Still waiting (${now.difference(start).inSeconds} s)');
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (target == null) {
        if (_stopWaiting) {
          AppLog.note('  Stopped waiting (button pressed); closing');
        } else {
          _logWindows('  No new window appeared in ${wait.inSeconds} s; closing');
        }
        return null;
      }
      final took = DateTime.now().difference(start);
      AppLog.note(
        '  New window after ${took.inSeconds} s: '
        '"${target.$2}"; ${_separateDesktop ? 'closing so it shows' : 'putting it in front'}',
      );
      // On a separate desktop, closing TrailerSaver is what shows it.
      if (_separateDesktop) return took;
      if (!hidden) await hide();
      _bringToFront(target.$1);
      // Give Windows a moment before our window is destroyed.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      _bringToFront(target.$1);
      return took;
    } catch (e) {
      AppLog.note('  Couldn\'t hand over the screen: $e');
      return null;
    } finally {
      await stop();
    }
  }

  /// For the playback log: the windows Windows has open now, front first.
  static void _logWindows(String why) {
    try {
      final all = _otherWindows();
      AppLog.note('$why. ${all.length} other windows open ($_rawCount in all); first ones:');
      for (final (h, title) in all.take(8)) {
        AppLog.note('    ${_windowsBefore.contains(h) ? '' : '[new] '}$title');
      }
    } catch (e) {
      AppLog.note('$why (couldn\'t list windows: $e)');
    }
  }

  static bool _handedOver = false;
  static bool _stopWaiting = false;

  /// Ends [handOverAfterLaunch]'s wait now (the user pressed a button).
  static void stopWaiting() => _stopWaiting = true;

  static void _bringToFront(int hwnd) {
    final user32 = DynamicLibrary.open('user32.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final threadOf = user32
        .lookupFunction<
          Uint32 Function(IntPtr, Pointer<Uint32>),
          int Function(int, Pointer<Uint32>)
        >('GetWindowThreadProcessId');
    final getForeground = user32.lookupFunction<IntPtr Function(), int Function()>(
      'GetForegroundWindow',
    );
    final attach = user32
        .lookupFunction<Int32 Function(Uint32, Uint32, Int32), int Function(int, int, int)>(
          'AttachThreadInput',
        );
    final setForeground = user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'SetForegroundWindow',
    );
    final bringToTop = user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'BringWindowToTop',
    );
    final isIconic = user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsIconic');
    final showWindow = user32.lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
      'ShowWindow',
    );
    final currentThread = kernel32.lookupFunction<Uint32 Function(), int Function()>(
      'GetCurrentThreadId',
    );
    const swRestore = 9;
    if (isIconic(hwnd) != 0) showWindow(hwnd, swRestore);
    final me = currentThread();
    final threads = {
      threadOf(getForeground(), nullptr),
      threadOf(hwnd, nullptr),
    }.where((t) => t != 0 && t != me).toList();
    final attached = [
      for (final t in threads)
        if (attach(me, t, 1) != 0) t,
    ];
    bringToTop(hwnd);
    setForeground(hwnd);
    for (final t in attached) {
      attach(me, t, 0);
    }
  }

  /// Puts the (normal-sized) window in the middle of [monitor], so going
  /// fullscreen fills that monitor. Windows picks the monitor the window
  /// is mostly on, so being roughly centred is all that matters.
  static Future<void> _moveTo(Monitor monitor) async {
    final ratio = await _ratio();
    const size = Size(640, 360);
    final centre = monitor.bounds.center / ratio;
    await windowManager.setFullScreen(false);
    await windowManager.setBounds(
      Rect.fromCenter(center: centre, width: size.width, height: size.height),
    );
  }

  static Future<double> _ratio() async {
    try {
      return windowManager.getDevicePixelRatio();
    } catch (_) {
      return 1;
    }
  }

  /// The window that was in front before TrailerSaver opened (Windows).
  static int _previous = 0;

  static void _rememberPrevious() {
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      _previous = user32.lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow')();
    } catch (_) {}
  }

  /// Dismissing the screensaver: get out of the way at once (hide, and put
  /// back whatever was in front before), so the rest of closing down is
  /// never seen. On Windows the window is hidden directly through Windows
  /// first: window_manager's hide alone could leave a black fullscreen
  /// window on screen until the app had fully closed.
  static Future<void> hideNow() async {
    if (!_isDesktop) return;
    _keepFilling(false);
    if (Platform.isWindows) {
      try {
        _hideNative();
      } catch (e) {
        AppLog.note('  Couldn\'t hide directly: $e');
      }
      try {
        final user32 = DynamicLibrary.open('user32.dll');
        final isWindow = user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
          'IsWindow',
        );
        if (_previous != 0 && isWindow(_previous) != 0) _bringToFront(_previous);
      } catch (_) {}
    }
    // Also tell window_manager, without waiting for it.
    unawaited(
      windowManager
          .setAlwaysOnTop(false)
          .then((_) => windowManager.hide())
          .catchError((Object _) {}),
    );
  }

  /// TrailerSaver's own main window (Windows), or 0.
  static int _ourWindow() {
    final user32 = DynamicLibrary.open('user32.dll');
    final findWindowEx = user32
        .lookupFunction<
          IntPtr Function(IntPtr, IntPtr, Pointer<Utf16>, Pointer<Utf16>),
          int Function(int, int, Pointer<Utf16>, Pointer<Utf16>)
        >('FindWindowExW');
    final threadOf = user32
        .lookupFunction<
          Uint32 Function(IntPtr, Pointer<Uint32>),
          int Function(int, Pointer<Uint32>)
        >('GetWindowThreadProcessId');
    final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
    final pidOut = calloc<Uint32>();
    try {
      var hwnd = 0;
      for (var guard = 0; guard < 200; guard++) {
        hwnd = findWindowEx(0, hwnd, cls, nullptr);
        if (hwnd == 0) return 0;
        threadOf(hwnd, pidOut);
        if (pidOut.value == pid) return hwnd;
      }
      return 0;
    } finally {
      calloc.free(cls);
      calloc.free(pidOut);
    }
  }

  /// Hides our window right now: off "always on top", then hidden.
  static void _hideNative() {
    final hwnd = _ourWindow();
    if (hwnd == 0) return;
    final user32 = DynamicLibrary.open('user32.dll');
    final setPos = user32
        .lookupFunction<
          Int32 Function(IntPtr, IntPtr, Int32, Int32, Int32, Int32, Uint32),
          int Function(int, int, int, int, int, int, int)
        >('SetWindowPos');
    final showWindow = user32.lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
      'ShowWindow',
    );
    const notTopmost = -2, swHide = 0;
    const noMove = 0x2, noSize = 0x1, noActivate = 0x10;
    setPos(hwnd, notTopmost, 0, 0, 0, 0, noMove | noSize | noActivate);
    showWindow(hwnd, swHide);
  }

  /// Ends the program at once (desktop), after [hideNow]: nothing left to
  /// show, and waiting for the video player to shut down can take seconds.
  static Future<void> quitNow() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      exit(0);
    }
    await quit();
  }

  static Future<void> quit() async {
    if (_isDesktop) {
      // Closing can hang on a busy video player; never stay around for it.
      await windowManager.destroy().timeout(const Duration(seconds: 2), onTimeout: () => exit(0));
    } else if (AndroidBridge.available) {
      await AndroidBridge.quit(); // also ends the screensaver
    } else {
      await SystemNavigator.pop();
    }
  }
}
