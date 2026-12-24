import 'dart:io';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../shell/menu_shell.dart';
import '../../core/app_version.dart';
import '../../core/models/store.dart';
import '../../core/result.dart';
import '../../platform/android_bridge.dart';
import '../../platform/window.dart';
import '../../platform/idle_watcher.dart';
import '../../platform/monitors.dart';
import '../../platform/windows_screensaver.dart';
import '../../services/catalog.dart';
import '../../services/favorites_store.dart';
import '../../services/offline_store.dart';
import '../../services/offline_sync.dart';
import '../../services/settings_store.dart';
import '../../services/updates.dart';
import '../app_theme.dart';
import '../platform_colors.dart';
import 'offline_screen.dart';
import '../../platform/app_home.dart';
import '../../platform/winhanced_links.dart';
import '../../services/app_log.dart';
import '../../services/menu_input.dart';

/// First-run and settings screen, built from [MenuShell] pages (the way
/// App Shortcuts works): a list of sections, each opening a page of big
/// rows. Every row works with the controller (D-pad + Ⓐ, ◀ ▶ to change a
/// choice), by touch, and with a keyboard.
class SettingsScreen extends StatefulWidget {
  final Settings initial;
  final String? error;
  final ValueChanged<Settings> onStart;
  final Future<void> Function() onClearCache;

  /// Saves settings without starting (used before installing the screensaver).
  final Future<void> Function(Settings) onSave;

  /// Whether Winhanced's library was found on this PC.
  final bool winhancedFound;

  /// Games per store in the Winhanced library (for the "Systems" switches).
  final Future<Map<Store, int>> Function() storeCounts;

  final FavoritesStore favorites;

  /// Called when the accent colour or light/dark mode changes, so the app
  /// can repaint immediately.
  final Future<void> Function(Settings) onAppearanceChanged;

  /// Offline mode: the background saver (and its store), applying changed
  /// settings right away, and "Download now".
  final OfflineSync offlineSync;
  final Future<void> Function(Settings) onOfflineChanged;
  final Future<void> Function(Settings) onDownloadNow;

  final Updates updates;
  final Future<void> Function() onInstallUpdate;

  /// Monitor choice or picture fit changed (saved right away).
  final Future<void> Function(Settings) onScreensChanged;

  /// Android: ES-DE found, its folder and the ROMs folder, and "look again"
  /// (saves settings, returns whether ES-DE was found).
  final bool esdeFound;
  final String? esdeFolder;
  final String? romFolder;
  final Future<bool> Function(Settings)? onFindEsde;

  /// Lists monitors; replaceable for tests.
  final Future<List<Monitor>> Function() listMonitors;

  /// Controller commands; the real controller unless a test says otherwise.
  final Stream<MenuCommand>? commands;

  /// Fill the screen without a title bar (off in tests).
  final bool fillScreen;

  const SettingsScreen({
    super.key,
    required this.initial,
    required this.onStart,
    required this.onClearCache,
    required this.onSave,
    required this.winhancedFound,
    required this.storeCounts,
    required this.favorites,
    required this.onAppearanceChanged,
    required this.offlineSync,
    required this.onOfflineChanged,
    required this.onDownloadNow,
    required this.updates,
    required this.onInstallUpdate,
    required this.onScreensChanged,
    this.listMonitors = Monitors.all,
    this.esdeFound = false,
    this.esdeFolder,
    this.romFolder,
    this.onFindEsde,
    this.error,
    this.commands,
    this.fillScreen = true,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  late String _apiKey = widget.initial.steamApiKey;
  late String _steamId = widget.initial.steamId;
  late String _esdePath = widget.initial.esdePath;
  late bool _esdeFound = widget.esdeFound;
  late bool _soundOn = widget.initial.soundOn;
  late double _volume = widget.initial.volume;
  late int _screensaverMinutes = widget.initial.screensaverMinutes;
  late int _playMinutes = widget.initial.playMinutes;
  late ShowGames _showGames = ShowGames.byName(widget.initial.showGames);
  late int _skipIntro = widget.initial.skipIntroSeconds;
  late bool _favoritesOnly = widget.initial.favoritesOnly;
  late Set<Store> _disabledStores = {...widget.initial.disabledStores};
  late AccentColor _accent = AccentColor.byName(widget.initial.accentColor);
  late AppearanceMode _mode = AppearanceMode.byName(widget.initial.appearanceMode);
  late OfflineMode _offlineMode = OfflineMode.byName(widget.initial.offlineMode);

  /// What the Offline mode switch turns back on (the last choice, else all).
  late OfflineMode _offlineOnMode = _offlineMode == OfflineMode.off
      ? OfflineMode.all
      : _offlineMode;
  late bool _offlineHd = widget.initial.offlineHd;
  late int _offlineLimitGb = widget.initial.offlineLimitGb;
  late List<String> _monitors = [...widget.initial.monitors];
  late bool _fillScreen = widget.initial.fillScreen;
  late String _batterySaver = widget.initial.batterySaver;
  late bool _idleWatcher = widget.initial.idleWatcher;
  List<Monitor>? _allMonitors;
  Map<Store, int>? _counts;

  // Android: permissions and the system screensaver.
  bool? _fileAccess;
  bool? _romAccess;
  ScreensaverInfo? _ssInfo;
  int? _pendingMinutes;

  final _shell = MenuShellController();

  Settings get _current => widget.initial.copyWith(
    steamApiKey: _apiKey.trim(),
    steamId: _steamId.trim(),
    esdePath: _esdePath.trim(),
    soundOn: _soundOn,
    volume: _volume,
    screensaverMinutes: _screensaverMinutes,
    playMinutes: _playMinutes,
    showGames: _showGames.name,
    discoveryMode: _showGames != ShowGames.installed,
    skipIntroSeconds: _skipIntro,
    favoritesOnly: _favoritesOnly,
    disabledStores: _disabledStores,
    accentColor: _accent.name,
    appearanceMode: _mode.name,
    offlineMode: _offlineMode.name,
    offlineHd: _offlineHd,
    offlineLimitGb: _offlineLimitGb,
    monitors: _monitors,
    fillScreen: _fillScreen,
    batterySaver: _batterySaver,
    idleWatcher: _idleWatcher,
  );

  @override
  void initState() {
    super.initState();
    _shell.push(_home());
    if (widget.fillScreen) AppWindow.menuFullScreen();
    widget.listMonitors().then((m) {
      _allMonitors = m;
      _shell.refresh();
    }, onError: (Object _) {});
    widget.storeCounts().then((c) {
      _counts = c;
      _shell.refresh();
    }, onError: (Object _) {});
    if (_android) {
      WidgetsBinding.instance.addObserver(this);
      _refreshAndroid();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shell.dispose();
    super.dispose();
  }

  /// Back from Android's permission or settings pages: check again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final hadAccess = _fileAccess;
    _refreshAndroid().then((_) {
      if (hadAccess == false && _fileAccess == true && !_esdeFound) _findEsde();
      final pending = _pendingMinutes;
      if (pending != null && (_ssInfo?.canSetTimeout ?? false)) _setAndroidMinutes(pending);
    });
  }

  Future<void> _refreshAndroid() async {
    final files = await AndroidBridge.hasFileAccess();
    final rom = widget.romFolder;
    final roms = rom == null ? null : await AndroidBridge.hasFolderAccess(rom);
    final info = await AndroidBridge.screensaverInfo();
    if (!mounted) return;
    _fileAccess = files;
    _romAccess = roms;
    _ssInfo = info;
    _shell.refresh();
  }

  Future<void> _setAndroidMinutes(int minutes) async {
    final ok = await AndroidBridge.setScreenTimeout(minutes);
    if (!mounted) return;
    if (ok) {
      _pendingMinutes = null;
      _toast('The screensaver starts after $minutes min idle (while charging).');
      await _refreshAndroid();
    } else {
      _pendingMinutes = minutes;
      _toast('Allow "Modify system settings" for TrailerSaver, then come back.');
    }
  }

  Future<void> _findEsde() async {
    final found = await widget.onFindEsde?.call(_current) ?? false;
    if (!mounted) return;
    _esdeFound = found;
    _shell.refresh();
    _toast(
      found
          ? 'ES-DE found. Press ☰ to play.'
          : 'ES-DE still not found. Check file access and the folder.',
    );
  }

  /// Turns one monitor on or off. Never leaves none on: that means "main".
  void _setMonitor(List<Monitor> all, Monitor m, bool on) {
    final current = Monitors.pick(all, _monitors).map((x) => x.id).toSet();
    on ? current.add(m.id) : current.remove(m.id);
    if (current.isEmpty) return;
    _monitors = [
      for (final x in all)
        if (current.contains(x.id)) x.id,
    ];
    widget.onScreensChanged(_current);
  }

  void _setOffline({OfflineMode? mode, bool? hd, int? limitGb}) {
    _offlineMode = mode ?? _offlineMode;
    if (_offlineMode != OfflineMode.off) _offlineOnMode = _offlineMode;
    _offlineHd = hd ?? _offlineHd;
    _offlineLimitGb = limitGb ?? _offlineLimitGb;
    widget.onOfflineChanged(_current);
  }

  void _confirmWipe() {
    final store = widget.offlineSync.store;
    _shell.push(
      confirmPage(
        shell: _shell,
        title: 'Delete saved trailers?',
        text:
            'This removes all ${store.count} saved trailers '
            '(${formatBytes(store.totalBytes)}) from this PC. Your settings and favorites '
            'stay. Trailers will still stream when you\'re online.',
        yes: 'Delete',
        onYes: () async {
          await widget.offlineSync.wipe();
          if (mounted) _toast('Saved trailers deleted.');
        },
      ),
    );
  }

  void _setAppearance({AccentColor? accent, AppearanceMode? mode}) {
    _accent = accent ?? _accent;
    _mode = mode ?? _mode;
    widget.onAppearanceChanged(_current);
  }

  /// Ⓑ on the home screen (or the Close tile): there's no title bar to
  /// close the window with.
  void _askClose() {
    if (_android) return;
    _shell.push(
      confirmPage(
        shell: _shell,
        title: 'Close TrailerSaver?',
        text: 'The screensaver and idle timer keep working when TrailerSaver is closed.',
        yes: 'Close',
        onYes: AppWindow.quit,
      ),
    );
  }

  bool get _canStart => _esdeFound || widget.winhancedFound || _current.hasSteamAccount;

  static bool get _android => AndroidBridge.available;

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text, style: const TextStyle(fontSize: 16)),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(24, 0, 24, 76),
        ),
      );
  }

  void _start() {
    if (!_canStart) {
      _toast(
        _android
            ? 'ES-DE wasn\'t found yet. See "Library".'
            : 'Winhanced wasn\'t found. Enter your Steam API key and Steam ID instead.',
      );
      return;
    }
    widget.onStart(_current);
  }

  Future<void> _installScreensaver() async {
    if (!_canStart) {
      _toast('Winhanced wasn\'t found. Enter your Steam API key and Steam ID first.');
      return;
    }
    if (_idleWatcher) {
      // Windows' screensaver instead of the idle timer.
      _idleWatcher = false;
      _shell.refresh();
      await IdleWatcher.disable();
    }
    await widget.onSave(_current);
    final result = await WindowsScreensaver.install(idleMinutes: _screensaverMinutes);
    if (!mounted) return;
    _toast(switch (result) {
      Ok() =>
        'TrailerSaver is now your screensaver. It starts after '
            '$_screensaverMinutes minute${_screensaverMinutes == 1 ? '' : 's'} idle.',
      Err(:final failure) => failure.message,
    });
  }

  Future<void> _setIdleWatcher(bool on) async {
    _idleWatcher = on;
    _shell.refresh();
    await widget.onScreensChanged(_current); // saved first: the timer reads it
    try {
      if (on) {
        // One or the other, so the trailers don't start twice.
        await WindowsScreensaver.disable();
        await IdleWatcher.enable();
        _toast(
          'TrailerSaver now starts after $_screensaverMinutes min idle, '
          'also over Winhanced and Xbox mode.',
        );
      } else {
        await IdleWatcher.disable();
        _toast('Idle timer off.');
      }
    } catch (e) {
      _toast('Could not change the idle timer: $e');
    }
  }

  Future<void> _disableScreensaver() async {
    final result = await WindowsScreensaver.disable();
    if (!mounted) return;
    _toast(result.isOk ? 'Windows screensaver turned off.' : result.failureOrNull!.message);
  }

  void _showText(String title, String text) => _shell.push(
    textPage(
      shell: _shell,
      title: title,
      text: text,
      onCopied: () => _toast('Copied. Paste it into your message.'),
    ),
  );

  Future<void> _showLog() async {
    final lines = await AppLog.tail(120);
    final starts = AppHome.startNotes();
    final scr = await WindowsScreensaver.currentPath();
    final scrFile = scr == null ? null : File(scr);
    if (!mounted) return;
    _showText(
      'Playback log',
      [
        if (starts.isNotEmpty) ...['— Starts —', ...starts, ''],
        if (WindowsScreensaver.isSupported) ...[
          '— Windows screensaver —',
          scr == null
              ? 'None chosen'
              : '$scr (${scrFile!.existsSync() ? '${scrFile.lengthSync()} bytes' : 'FILE MISSING'})',
          'This program: ${Platform.resolvedExecutable} (${File(Platform.resolvedExecutable).lengthSync()} bytes)',
        ],
        '',
        '— Playback log (newest at the bottom) —',
        if (lines.isEmpty) 'Nothing logged yet.' else ...lines,
      ].join('\n'),
    );
  }

  Future<void> _findWinhancedLinks() async {
    final progress = ValueNotifier<(String, double?)>(('Starting…', null));
    var cancelled = false;
    final page = MenuPage(
      title: 'Finding Winhanced links',
      listenable: progress,
      onBack: () {
        cancelled = true;
        progress.value = ('Stopping…', progress.value.$2);
      },
      items: () {
        final (step, done) = progress.value;
        return [
          MenuItem(
            done == null ? step : '${(done * 100).round()}%',
            detail: done == null ? '' : step,
            detailLines: 2,
            below: LinearProgressIndicator(value: done),
          ),
          MenuItem(
            'Stop',
            icon: Icons.stop_rounded,
            onSelect: () {
              cancelled = true;
              progress.value = ('Stopping…', progress.value.$2);
            },
          ),
        ];
      },
      selected: 1,
    );
    _shell.push(page);
    final report = await WinhancedLinks.report(
      onProgress: (step, done) => progress.value = (step, done),
      cancelled: () => cancelled,
    );
    if (!mounted) return;
    _shell.popTo(page);
    _shell.pop();
    progress.dispose();
    _showText('Winhanced links', report);
  }

  /// A row whose value is one of [options]: ◀ ▶ step through them, Ⓐ (or a
  /// tap) opens the whole list.
  MenuItem _choice<T>(
    String title,
    List<T> options,
    T current,
    String Function(T) label,
    void Function(T) set, {
    String detail = '',
    IconData? icon,
    Color? iconColor,
    Color? Function(T)? colorOf,
    int cells = 0,
  }) {
    final at = options.indexOf(current);
    return MenuItem(
      title,
      detail: detail,
      icon: icon,
      iconColor: iconColor,
      cells: cells,
      value: at < 0 ? label(current) : label(options[at]),
      onAdjust: (step) {
        final i = at < 0 ? 0 : (at + step) % options.length;
        set(options[i < 0 ? i + options.length : i]);
        _shell.refresh();
      },
      onSelect: () => _shell.push(
        MenuPage(
          title: title,
          text: detail.isEmpty ? null : () => detail,
          selected: at < 0 ? 0 : at,
          items: () => [
            for (final o in options)
              MenuItem(
                label(o),
                cells: 1,
                detail: o == current ? 'Current' : '',
                icon: colorOf != null
                    ? (o == current ? Icons.check_circle_rounded : Icons.circle)
                    : (o == current ? Icons.check_circle_rounded : Icons.circle_outlined),
                iconColor: colorOf?.call(o),
                onSelect: () {
                  _shell.pop();
                  set(o);
                  _shell.refresh();
                },
              ),
          ],
        ),
      ),
    );
  }

  MenuItem _toggle(
    String title,
    bool on,
    void Function(bool) set, {
    String detail = '',
    IconData? icon,
    Color? iconColor,
    bool enabled = true,
    int cells = 0,
  }) => MenuItem(
    title,
    detail: detail,
    icon: icon,
    iconColor: iconColor,
    cells: cells,
    toggle: on,
    enabled: enabled,
    onSelect: () {
      set(!on);
      _shell.refresh();
    },
  );

  /// Types a value with the on-screen keyboard (or a real one).
  void _edit(String title, String value, ValueChanged<String> done, {bool hidden = false}) =>
      _shell.push(
        keyboardPage(
          shell: _shell,
          title: title,
          value: value,
          hidden: hidden,
          onDone: (v) {
            done(v);
            _shell.refresh();
          },
        ),
      );

  /// A big tile on the home screen that opens a section's page.
  MenuItem _section(
    String title,
    IconData icon,
    String detail,
    MenuPage Function() page, {
    Color? color,
  }) => MenuItem(
    title,
    detail: detail,
    icon: icon,
    iconColor: color,
    cells: 1,
    onSelect: () => _shell.push(page()),
  );

  static String _minutes(int m) => '$m min';

  // ── Pages ──────────────────────────────────────────────────────────────

  MenuPage _home() => MenuPage(
    title: 'TrailerSaver',
    listenable: Listenable.merge([widget.updates, widget.favorites]),
    text: () => widget.error == null ? '' : '⚠ ${widget.error}',
    keys: () => {MenuKey.start: MenuAction('Play trailers', _start)},
    onBack: _askClose,
    items: () {
      final update = widget.updates.available;
      final showUpdate =
          update != null &&
          widget.updates.state == UpdateState.available &&
          widget.updates.supported;
      return [
        MenuItem(
          'Play trailers',
          detail: _canStart ? 'Start the shuffle' : 'Set up a library first',
          icon: Icons.play_arrow_rounded,
          accent: true,
          cells: 2,
          onSelect: _start,
        ),
        if (showUpdate)
          MenuItem(
            'Update available (build ${update.build})',
            detail: update.notes.isEmpty ? 'Ⓐ installs it' : update.notes,
            icon: Icons.system_update_rounded,
            iconColor: Colors.lightGreen,
            cells: 2,
            onSelect: widget.onInstallUpdate,
          ),
        _section(
          'Games',
          Icons.sports_esports_rounded,
          [
            _android
                ? (_esdeFound ? 'ES-DE' : 'ES-DE not found')
                : widget.winhancedFound
                ? 'Winhanced'
                : 'Winhanced not found',
            _showGames.label,
            if (_offlineMode != OfflineMode.off) 'offline on',
          ].join(' · '),
          _gamesPage,
          color: Colors.blue,
        ),
        _section(
          'Trailers',
          Icons.movie_rounded,
          '${_soundOn ? 'Sound ${_volume.round()}%' : 'Sound off'} · '
              '${_fillScreen ? 'fill screen' : 'whole picture'}',
          _trailersPage,
          color: Colors.orange,
        ),
        if (_android)
          _section(
            'Screensaver',
            Icons.bedtime_rounded,
            _ssInfo?.chosen == true ? 'TrailerSaver is your screen saver' : 'Not set up',
            _androidScreensaverPage,
            color: Colors.indigoAccent,
          ),
        if (WindowsScreensaver.isSupported)
          _section(
            'Screensaver',
            Icons.bedtime_rounded,
            _idleWatcher ? 'Starts after $_screensaverMinutes min' : 'Idle timer off',
            _windowsScreensaverPage,
            color: Colors.indigoAccent,
          ),
        _section(
          'Look & screens',
          Icons.palette_rounded,
          '${_mode.label} · ${_accent.label}',
          _lookPage,
          color: Colors.pinkAccent,
        ),
        _section(
          'Power',
          Icons.battery_saver_rounded,
          'Saver: ${_batteryLabel(_batterySaver).toLowerCase()}'
              '${_playMinutes == 0 ? '' : ' · stops after $_playMinutes min'}',
          _powerPage,
          color: Colors.green,
        ),
        _section(
          'Help & updates',
          Icons.help_rounded,
          AppVersion.label,
          _helpPage,
          color: Colors.lightGreen,
        ),
        if (!_android)
          MenuItem(
            'Close',
            detail: 'Close TrailerSaver',
            icon: Icons.power_settings_new_rounded,
            iconColor: Colors.grey,
            cells: 1,
            onSelect: _askClose,
          ),
      ];
    },
  );

  /// What plays: where games come from, which ones, and offline mode
  /// (user: library and offline belong together, offline as a switch).
  MenuPage _gamesPage() {
    final sync = widget.offlineSync;
    return MenuPage(
      title: 'Games',
      listenable: Listenable.merge([sync, sync.store, sync.hidden, widget.favorites]),
      text: () =>
          'What plays: where your games come from, which ones, and saving trailers '
          'to play without internet.',
      items: () {
        final favorites = widget.favorites.items.length;
        final hidden = sync.hidden.items.length;
        final offline = _offlineMode != OfflineMode.off;
        return [
          _section(
            'Library',
            Icons.video_library_rounded,
            _android
                ? (_esdeFound ? 'ES-DE found' : 'ES-DE not found yet')
                : widget.winhancedFound
                ? 'Winhanced found'
                : 'Winhanced not found',
            _libraryPage,
            color: Colors.blue,
          ),
          _choice(
            'Show games',
            ShowGames.values,
            _showGames,
            (g) => g.label,
            (g) => _showGames = g,
            icon: Icons.filter_list_rounded,
            iconColor: Colors.lightBlue,
            cells: 1,
          ),
          _section(
            'Systems',
            Icons.grid_view_rounded,
            _disabledStores.isEmpty ? 'All on' : '${_disabledStores.length} turned off',
            _systemsPage,
            color: Colors.purpleAccent,
          ),
          _section(
            'Favorites',
            Icons.star_rounded,
            '${favorites == 0 ? 'None yet' : '$favorites starred'}'
                '${_favoritesOnly ? ' · only these' : ''}',
            _favoritesPage,
            color: Colors.amber,
          ),
          MenuItem(
            'Hidden games',
            detail: hidden == 0 ? 'None' : '$hidden not played',
            icon: Icons.visibility_off_rounded,
            iconColor: Colors.orange,
            cells: 1,
            onSelect: () => _shell.push(hiddenGamesPage(shell: _shell, sync: sync)),
          ),
          _section(
            'Steam account',
            Icons.person_rounded,
            '${widget.winhancedFound ? 'Optional · ' : ''}'
                '${_current.hasSteamAccount ? 'entered' : 'not entered'}',
            _steamPage,
            color: Colors.lightBlue,
          ),
          _toggle(
            'Offline mode',
            offline,
            (v) => _setOffline(mode: v ? _offlineOnMode : OfflineMode.off),
            detail: offline ? '${_n(sync.store.count)} saved' : 'Streams only',
            icon: Icons.download_for_offline_rounded,
            iconColor: Colors.teal,
            cells: 1,
          ),
          _section(
            'Saved trailers',
            Icons.sd_storage_rounded,
            offline
                ? '${_offlineMode.label} · ${_offlineHd ? 'HD' : 'smaller'}'
                : '${_n(sync.store.count)} on this device',
            _offlinePage,
            color: Colors.teal,
          ),
        ];
      },
    );
  }

  /// How trailers play.
  MenuPage _trailersPage() {
    final sound = _soundPage(), picture = _screensPage(monitors: false);
    return MenuPage(title: 'Trailers', items: () => [...sound.items(), ...picture.items()]);
  }

  MenuPage _lookPage() {
    final look = _appearancePage(), screens = _screensPage(picture: false);
    return MenuPage(title: 'Look & screens', items: () => [...look.items(), ...screens.items()]);
  }

  MenuPage _powerPage() {
    final battery = _batteryPage(), time = _playTimePage();
    return MenuPage(title: 'Power', items: () => [...battery.items(), ...time.items()]);
  }

  MenuPage _helpPage() {
    final updates = _updatesPage(), help = _troubleshootingPage();
    return MenuPage(
      title: 'Help & updates',
      listenable: widget.updates,
      text: () =>
          'Updates, and what TrailerSaver did lately: which trailers it tried, whether they '
          'played, and why any were skipped. Copy the log to send it along with a problem.',
      items: () => [...updates.items(), ...help.items()],
    );
  }

  MenuPage _libraryPage() => MenuPage(
    title: 'Library',
    items: () => [
      if (_android) ...[
        MenuItem(
          _esdeFound ? 'Using ES-DE' : 'ES-DE not found yet',
          detail: _esdeFound
              ? 'Games with downloaded videos, from ${widget.esdeFolder}. '
                    'Read-only: TrailerSaver never changes ES-DE.'
              : 'TrailerSaver plays the videos ES-DE downloaded for your games.',
          icon: _esdeFound ? Icons.check_circle : Icons.info_outline,
          iconColor: _esdeFound ? Colors.green : null,
        ),
        if (_fileAccess == false)
          MenuItem(
            'Allow file access',
            detail: 'TrailerSaver needs "All files access" to read ES-DE and your ROMs.',
            icon: Icons.folder_open_rounded,
            onSelect: AndroidBridge.requestFileAccess,
          ),
        MenuItem(
          'ES-DE folder',
          detail: _esdePath.isEmpty
              ? 'Empty: found by itself (e.g. /storage/emulated/0/ES-DE)'
              : _esdePath,
          icon: Icons.edit_rounded,
          onSelect: () => _edit('ES-DE folder', _esdePath, (v) => _esdePath = v),
        ),
        MenuItem('Look for ES-DE again', icon: Icons.search_rounded, onSelect: _findEsde),
        if (_esdeFound && widget.romFolder != null)
          MenuItem(
            _romAccess == true
                ? 'Emulators can open your ROMs folder'
                : 'Allow emulators to open your ROMs folder',
            detail:
                'Some emulators (like Cemu) are given games through Android\'s folder '
                'access. Pick ${widget.romFolder} and tap "Use this folder".',
            icon: _romAccess == true ? Icons.check_circle : Icons.lock_open_rounded,
            iconColor: _romAccess == true ? Colors.green : null,
            onSelect: _romAccess == true
                ? null
                : () async {
                    await AndroidBridge.requestFolderAccess(widget.romFolder!);
                    await _refreshAndroid();
                  },
          ),
        const MenuItem(
          'Steam and other PC games',
          detail:
              'In DroidDeck, turn on "Frontend files" and point it at a folder ES-DE reads '
              '(for example ROMs/steam). Their trailers come from the Steam store and Ⓐ '
              'starts them through DroidDeck.',
          detailLines: 4,
          icon: Icons.info_outline,
        ),
      ] else
        MenuItem(
          widget.winhancedFound ? 'Using your Winhanced library' : 'Winhanced not found on this PC',
          detail: widget.winhancedFound
              ? 'Every store Winhanced knows about. Read-only: TrailerSaver never changes it.'
              : 'Enter a Steam account (in "Steam account") to use your Steam library instead.',
          icon: widget.winhancedFound ? Icons.check_circle : Icons.info_outline,
          iconColor: widget.winhancedFound ? Colors.green : null,
        ),
      _choice(
        'Show games',
        ShowGames.values,
        _showGames,
        (m) => m.label,
        (m) => _showGames = m,
        detail:
            '${_showGames.hint}. Games that aren\'t installed are tagged; Ⓐ opens their '
            'install page. Switch any time during trailers with D-pad up/down.',
        icon: Icons.filter_list_rounded,
      ),
    ],
  );

  MenuPage _systemsPage() => MenuPage(
    title: 'Systems',
    text: () => 'Choose which stores and systems play trailers. Ⓐ or a tap turns one on or off.',
    items: () {
      final counts = _counts ?? const <Store, int>{};
      final stores = widget.winhancedFound && counts.isNotEmpty
          ? Store.values.where(counts.containsKey).toList()
          : Store.values;
      return [
        for (final store in stores)
          _toggle(
            store.label,
            !_disabledStores.contains(store),
            (on) {
              _disabledStores = {..._disabledStores};
              on ? _disabledStores.remove(store) : _disabledStores.add(store);
            },
            detail: [
              if (counts[store] != null) '${_n(counts[store]!)} games',
              if (store == Store.playstation) 'Remote Play',
              if (store == Store.emulated && !_android) 'Coming later',
            ].join(' · '),
            icon: switch (store) {
              Store.playstation => Icons.videogame_asset_rounded,
              Store.emulated => Icons.memory_rounded,
              _ => Icons.sports_esports_rounded,
            },
            iconColor: storeColor(store),
            cells: 1,
          ),
      ];
    },
  );

  MenuPage _favoritesPage() => MenuPage(
    title: 'Favorites',
    listenable: widget.favorites,
    items: () => [
      _toggle(
        'Favorites only',
        _favoritesOnly,
        (v) => _favoritesOnly = v,
        detail: 'Play only trailers you starred with Ⓨ or F.',
        icon: Icons.filter_alt_rounded,
      ),
      if (widget.favorites.items.isEmpty)
        const MenuItem(
          'No favorites yet',
          detail: 'Press Ⓨ (or F) while a trailer plays, or tap the screen and press Star.',
          icon: Icons.info_outline,
        ),
      for (final f in widget.favorites.items)
        MenuItem(
          f.title,
          detail: f.system,
          cells: 1,
          icon: Icons.star_rounded,
          iconColor: Colors.amber,
          onSelect: () => _shell.push(
            confirmPage(
              shell: _shell,
              title: f.title,
              text: 'Remove ${f.title} from your favorites?',
              yes: 'Remove from favorites',
              onYes: () => widget.favorites.remove(f.key),
            ),
          ),
        ),
    ],
  );

  MenuPage _offlinePage() {
    final sync = widget.offlineSync;
    void openList() {
      void download() => widget.onDownloadNow(_current);
      _shell.push(
        offlinePage(
          shell: _shell,
          sync: sync,
          onDownloadNow: _offlineMode == OfflineMode.off ? null : download,
          onDeleteAll: _confirmWipe,
        ),
      );
    }

    return MenuPage(
      title: 'Saved trailers',
      listenable: Listenable.merge([sync, sync.store]),
      text: () =>
          'Keep trailers on this PC so they play without internet. They save in the '
          'background while TrailerSaver plays, or choose "Download now".',
      items: () {
        final on = _offlineMode != OfflineMode.off;
        return [
          _choice(
            'Save trailers',
            OfflineMode.values,
            _offlineMode,
            (m) => m.label,
            (m) => _setOffline(mode: m),
            icon: Icons.download_for_offline_rounded,
          ),
          if (on) ...[
            _choice(
              'Quality',
              const [true, false],
              _offlineHd,
              (hd) => hd ? 'HD' : 'Smaller',
              (hd) => _setOffline(hd: hd),
              detail: _offlineHd
                  ? 'Best picture. Roughly 50–150 MB per trailer.'
                  : 'About 480p. Roughly 10–30 MB per trailer, so many more fit.',
              icon: Icons.high_quality_rounded,
            ),
            _choice(
              'Storage limit',
              const [1, 2, 5, 10, 20, 50, 100, 0],
              _offlineLimitGb,
              (gb) => gb == 0 ? 'No limit' : '$gb GB',
              (gb) => _setOffline(limitGb: gb),
              icon: Icons.sd_storage_rounded,
            ),
          ],
          _offlineStatus(sync, on ? _offlineLimitGb : null),
          MenuItem(
            'See all trailers',
            detail: 'Every game by platform: what\'s saved, delete or hide some',
            icon: Icons.list_alt_rounded,
            onSelect: openList,
          ),
          if (sync.busy)
            MenuItem('Stop downloading', icon: Icons.stop_rounded, onSelect: sync.stop)
          else
            MenuItem(
              'Download now',
              detail: on ? '' : 'Turn on "Save trailers" first',
              icon: Icons.download_rounded,
              enabled: on,
              onSelect: () => widget.onDownloadNow(_current),
            ),
          MenuItem(
            'Delete saved trailers',
            icon: Icons.delete_outline_rounded,
            enabled: sync.store.count > 0 || sync.busy,
            onSelect: _confirmWipe,
          ),
        ];
      },
    );
  }

  /// "Saved: 12 trailers · 845 MB of 10 GB" and what's happening now.
  MenuItem _offlineStatus(OfflineSync sync, int? limit) {
    final store = sync.store;
    final used = store.totalBytes;
    final limitBytes = limit == null || limit == 0 ? null : limit * 1000 * 1000 * 1000;
    final scanning = sync.scanning;
    final progress = sync.progress;
    final left = progress.total - progress.saved - progress.failed;
    final looking =
        scanning != null &&
        (scanning.status == CatalogStatus.findingTrailers ||
            scanning.status == CatalogStatus.loadingLibrary);
    final lines = [
      if (progress.total > 0)
        'Trailers downloaded: ${_n(progress.saved)} of ${_n(progress.total)}'
            '${left > 0 ? ' · ${_n(left)} to go' : ' · all done'}'
            '${progress.failed > 0 ? ' · ${_n(progress.failed)} can\'t be saved' : ''}',
      if (progress.total > 0 && looking)
        'Still checking your library (${_n(scanning.checkedGames)} of '
            '${_n(scanning.totalGames)} games), so the total may grow.',
      if (sync.current != null) 'Saving ${sync.current}…',
      if (sync.current == null && progress.total == 0 && looking)
        'Looking for trailers… ${_n(scanning.checkedGames)} of ${_n(scanning.totalGames)} games',
      if (sync.full)
        'Storage limit reached: new trailers aren\'t being saved. Raise the limit or delete some.',
      if (sync.savedCount > 0 || sync.failedCount > 0)
        'This session: ${sync.savedCount} saved'
            '${sync.failedCount > 0 ? ', ${sync.failedCount} couldn\'t be saved' : ''}.',
    ];
    return MenuItem(
      store.count == 0
          ? 'No trailers saved on this PC'
          : 'Saved: ${store.count} trailer${store.count == 1 ? '' : 's'} · ${formatBytes(used)}'
                '${limitBytes == null ? '' : ' of $limit GB'}',
      detail: lines.join('\n'),
      detailLines: 6,
      icon: Icons.sd_storage_outlined,
      below: limitBytes == null && progress.total == 0
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (limitBytes != null)
                  LinearProgressIndicator(value: (used / limitBytes).clamp(0, 1)),
                if (limitBytes != null && progress.total > 0) const SizedBox(height: 8),
                if (progress.total > 0)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      minHeight: 10,
                      value: ((progress.saved + progress.failed) / progress.total).clamp(0, 1),
                    ),
                  ),
              ],
            ),
    );
  }

  MenuPage _steamPage() => MenuPage(
    title: widget.winhancedFound ? 'Steam account (optional)' : 'Steam account',
    text: () => widget.winhancedFound
        ? 'Only used if the Winhanced library can\'t be read. You can leave these empty.'
        : 'Needed to load your Steam games.',
    items: () => [
      MenuItem(
        'Steam Web API key',
        detail: _apiKey.isEmpty
            ? 'Not entered. Get one at steamcommunity.com/dev/apikey'
            : '•' * _apiKey.length.clamp(0, 32),
        icon: Icons.key_rounded,
        onSelect: () => _edit('Steam Web API key', _apiKey, (v) => _apiKey = v, hidden: true),
      ),
      MenuItem(
        'Steam ID or profile URL',
        detail: _steamId.isEmpty
            ? 'e.g. 76561198000000000 or steamcommunity.com/id/yourname. Your profile\'s '
                  '"Game details" must be Public.'
            : _steamId,
        icon: Icons.badge_rounded,
        onSelect: () => _edit('Steam ID or profile URL', _steamId, (v) => _steamId = v),
      ),
    ],
  );

  MenuPage _appearancePage() => MenuPage(
    title: 'Appearance',
    items: () => [
      _choice(
        'Mode',
        AppearanceMode.values,
        _mode,
        (m) => m.label,
        (m) => _setAppearance(mode: m),
        icon: Icons.contrast_rounded,
      ),
      _choice(
        'Accent color',
        AccentColor.values,
        _accent,
        (a) => a.label,
        (a) => _setAppearance(accent: a),
        colorOf: (a) => a.color,
        detail: 'Also used for the game name card on trailers.',
        icon: Icons.circle,
        iconColor: _accent.color,
      ),
    ],
  );

  /// Monitors and/or the picture settings (fill the screen, skip openings).
  MenuPage _screensPage({bool monitors = true, bool picture = true}) => MenuPage(
    title: 'Screens',
    items: () => [
      for (final i in _screenItems())
        if (i.icon == Icons.monitor_rounded ? monitors : picture) i,
    ],
  );

  List<MenuItem> _screenItems() {
    final all = _allMonitors ?? const <Monitor>[];
    final on = Monitors.pick(all, _monitors).map((m) => m.id).toSet();
    return [
      if (!_android && all.length < 2)
        MenuItem(
          _allMonitors == null ? 'Looking for monitors…' : 'One monitor',
          detail: 'Trailers play on your monitor. Connect another and they can play on both.',
          icon: Icons.monitor_rounded,
        ),
      if (!_android && all.length >= 2)
        for (final (i, m) in all.indexed)
          _toggle(
            m.label(i),
            on.contains(m.id),
            (v) => _setMonitor(all, m, v),
            detail: 'Each monitor shows its own trailer; stopping one stops them all.',
            icon: Icons.monitor_rounded,
          ),
      _toggle(
        'Fill the screen',
        _fillScreen,
        (v) {
          _fillScreen = v;
          widget.onScreensChanged(_current);
        },
        detail: _fillScreen
            ? 'On: no black bars. If a trailer\'s shape differs from the monitor '
                  '(e.g. ultrawide), its edges are cropped.'
            : 'Off: the whole trailer is shown, with black bars if needed.',
        icon: Icons.fit_screen_rounded,
      ),
      _choice(
        'Skip trailer openings',
        const [0, 3, 5, 8, 12],
        _skipIntro,
        (s) => s == 0 ? 'Off' : '$s s',
        (s) => _skipIntro = s,
        detail: 'Start each trailer a few seconds in, past logos and black screens.',
        icon: Icons.fast_forward_rounded,
      ),
    ];
  }

  MenuPage _soundPage() => MenuPage(
    title: 'Sound',
    items: () => [
      _toggle(
        'Play trailer sound',
        _soundOn,
        (v) => _soundOn = v,
        detail: 'Off by default',
        icon: Icons.volume_up_rounded,
      ),
      MenuItem(
        'Volume',
        detail: _soundOn ? '' : 'Turn on the sound first',
        icon: Icons.volume_down_rounded,
        value: '${_volume.round()}%',
        enabled: _soundOn,
        onAdjust: (step) {
          _volume = (_volume + step * 5).clamp(0, 100).toDouble();
          _shell.refresh();
        },
        below: LinearProgressIndicator(value: _volume / 100),
      ),
    ],
  );

  MenuPage _playTimePage() => MenuPage(
    title: 'Play time',
    items: () => [
      _choice(
        'Stop trailers after',
        const [0, 5, 10, 15, 30, 45, 60, 90, 120],
        _playMinutes,
        (m) => m == 0 ? 'No limit' : _minutes(m),
        (m) => _playMinutes = m,
        detail:
            'Stop trailers after this long. The screen then goes black so your monitor can '
            'switch off as usual.',
        icon: Icons.timer_rounded,
      ),
    ],
  );

  static String _batteryLabel(String v) => switch (v) {
    'on' => 'Always',
    'off' => 'Never',
    _ => 'When unplugged',
  };

  MenuPage _batteryPage() => MenuPage(
    title: 'Battery saver',
    items: () => [
      _choice(
        'Battery saver',
        const ['auto', 'on', 'off'],
        _batterySaver,
        _batteryLabel,
        (v) {
          _batterySaver = v;
          widget.onScreensChanged(_current);
        },
        detail:
            'Uses less power: plays trailers at lower quality, and pauses offline downloads '
            'and looking up new trailers. On a desktop PC "When unplugged" never kicks in.',
        icon: Icons.battery_saver_rounded,
      ),
    ],
  );

  MenuPage _androidScreensaverPage() => MenuPage(
    title: 'Screensaver',
    text: () =>
        'Android can start TrailerSaver by itself when the handheld sits idle. Android only '
        'starts screensavers while charging or docked, not on battery; on battery, open '
        'TrailerSaver and press ☰.',
    items: () {
      final chosen = _ssInfo?.chosen;
      final current = _ssInfo?.timeoutMinutes;
      return [
        MenuItem(
          chosen == true
              ? 'TrailerSaver is your screen saver'
              : 'Choose TrailerSaver as the screen saver',
          detail:
              'In Android\'s "Screen saver" page: pick TrailerSaver, turn it on, and set '
              '"When to start" to "While charging" (or "Either").',
          icon: chosen == true ? Icons.check_circle : Icons.settings_rounded,
          iconColor: chosen == true ? Colors.green : null,
          onSelect: AndroidBridge.openScreensaverSettings,
        ),
        _choice(
          'Start after',
          const [1, 2, 3, 5, 10, 15, 30],
          current ?? 5,
          _minutes,
          _setAndroidMinutes,
          detail:
              'This is Android\'s screen timeout: on battery the screen just turns off after '
              'this long, as usual. The first time, Android asks you to allow TrailerSaver to '
              '"Modify system settings".',
          icon: Icons.timer_rounded,
        ),
      ];
    },
  );

  MenuPage _windowsScreensaverPage() => MenuPage(
    title: 'Windows screensaver',
    text: () =>
        'Start TrailerSaver automatically when the PC is idle. Keep this folder where it is: '
        'Windows runs the app from here.',
    items: () => [
      _choice(
        'Start after',
        const [1, 2, 3, 5, 10, 15, 20, 30, 45, 60],
        _screensaverMinutes,
        _minutes,
        (m) {
          _screensaverMinutes = m;
          // The idle timer reads it from saved settings.
          if (_idleWatcher) widget.onScreensChanged(_current);
        },
        icon: Icons.timer_rounded,
      ),
      _toggle(
        'Start over Winhanced and Xbox mode',
        _idleWatcher,
        _setIdleWatcher,
        detail:
            'Starts the trailers by itself after the time above with no controller, keyboard '
            'or mouse use, even over Winhanced or Xbox mode (where Windows\' own screensaver '
            'never starts). Does not start while a game is in front.',
        icon: Icons.sports_esports_rounded,
      ),
      if (_idleWatcher)
        MenuItem(
          'Restart the idle timer',
          detail: 'If it says it isn\'t running',
          icon: Icons.restart_alt_rounded,
          onSelect: () async {
            await IdleWatcher.restart();
            _toast('Starting the idle timer…');
          },
          below: const _IdleStatus(),
        ),
      MenuItem(
        'Use as my screensaver',
        detail: 'Windows\' own screensaver (doesn\'t start over Xbox mode)',
        icon: Icons.desktop_windows_rounded,
        onSelect: _installScreensaver,
      ),
      MenuItem(
        'Turn screensaver off',
        icon: Icons.do_not_disturb_on_outlined,
        onSelect: _disableScreensaver,
      ),
      MenuItem(
        'Open Windows screensaver settings',
        icon: Icons.open_in_new_rounded,
        onSelect: WindowsScreensaver.openWindowsSettings,
      ),
    ],
  );

  MenuPage _troubleshootingPage() => MenuPage(
    title: 'Troubleshooting',
    text: () =>
        'What TrailerSaver did lately: which trailers it tried, whether they played, and why '
        'any were skipped. Copy it to send it along with a problem.',
    items: () => [
      MenuItem('Show playback log', icon: Icons.receipt_long_rounded, onSelect: _showLog),
      MenuItem(
        'Trailers that didn\'t play',
        icon: Icons.videocam_off_outlined,
        onSelect: () async {
          final lines = await AppLog.problems();
          if (!mounted) return;
          _showText(
            'Trailers that didn\'t play',
            lines.isEmpty
                ? 'None so far. Trailers that fail from now on are listed here, with the reason.'
                : lines.join('\n\n'),
          );
        },
      ),
      if (WinhancedLinks.isSupported && widget.winhancedFound)
        MenuItem('Find Winhanced links', icon: Icons.link_rounded, onSelect: _findWinhancedLinks),
      MenuItem(
        'Refresh trailers (clear cache)',
        detail: 'Trailers are looked up again on the next start.',
        icon: Icons.refresh_rounded,
        onSelect: () async {
          await widget.onClearCache();
          _toast('Cache cleared. Trailers will be looked up again on the next start.');
        },
      ),
    ],
  );

  MenuPage _updatesPage() {
    final updates = widget.updates;
    return MenuPage(
      title: 'Updates',
      listenable: updates,
      items: () {
        final info = updates.available;
        final status = switch (updates.state) {
          UpdateState.idle => null,
          UpdateState.checking => 'Checking…',
          UpdateState.upToDate => 'You have the newest version.',
          UpdateState.available =>
            'Build ${info?.build} is available.'
                '${info != null && info.notes.isNotEmpty ? '\nWhat\'s new: ${info.notes}' : ''}',
          UpdateState.downloading => 'Downloading update… ${(updates.progress * 100).round()}%',
          UpdateState.installing => 'Installing. TrailerSaver will restart in a moment.',
          UpdateState.error => updates.error,
        };
        final busy =
            updates.state == UpdateState.checking ||
            updates.state == UpdateState.downloading ||
            updates.state == UpdateState.installing;
        final lastResult = switch (updates.lastResult) {
          (true, final m) => '✓ $m',
          (false, final m) =>
            '$m\nYou can also download the zip from GitHub and copy it over the TrailerSaver '
                'folder.',
          _ => null,
        };
        return [
          MenuItem(
            'Installed: ${AppVersion.label}',
            detail: [
              ?lastResult,
              ?status,
              if (updates.installPath != null) 'Folder: ${updates.installPath}',
              ?updates.locationProblem,
              'Your settings, favorites and saved trailers are kept when updating.',
            ].join('\n'),
            detailLines: 8,
            icon: Icons.info_outline,
            below: updates.state == UpdateState.downloading
                ? LinearProgressIndicator(value: updates.progress == 0 ? null : updates.progress)
                : null,
          ),
          if (info != null &&
              updates.supported &&
              (updates.state == UpdateState.available || updates.state == UpdateState.error))
            MenuItem(
              updates.state == UpdateState.error ? 'Try again' : 'Update now',
              icon: Icons.system_update_rounded,
              accent: true,
              onSelect: widget.onInstallUpdate,
            ),
          MenuItem(
            'Check for updates',
            icon: Icons.refresh_rounded,
            enabled: !busy,
            onSelect: updates.check,
          ),
          if (updates.openFolder != null)
            MenuItem('Open folder', icon: Icons.folder_open_rounded, onSelect: updates.openFolder),
        ];
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: MenuShell(
        controller: _shell,
        onStart: _start,
        corner: AppVersion.label,
        commands: widget.commands,
      ),
    ),
  );
}

/// Live view of the Windows idle timer: how long it has seen no input, and
/// whether the program in front counts as a launcher.
class _IdleStatus extends StatefulWidget {
  const _IdleStatus();

  @override
  State<_IdleStatus> createState() => _IdleStatusState();
}

class _IdleStatusState extends State<_IdleStatus> {
  Map<String, Object?>? _s;
  bool _loaded = false;
  String? _note;
  bool _restarting = false;
  Timer? _timer;
  (int?, int?) _screenOff = (null, null);

  @override
  void initState() {
    super.initState();
    _refresh();
    IdleWatcher.screenOffSeconds().then((v) {
      if (mounted) setState(() => _screenOff = v);
    });
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final s = await IdleWatcher.status();
    final note = await IdleWatcher.lastNote();
    if (mounted) {
      setState(() {
        _s = s;
        _note = note;
        _loaded = true;
      });
    }
  }

  static String _clock(Object? seconds) {
    final t = seconds is int ? seconds : 0;
    return '${t ~/ 60}:${(t % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = _s;
    if (!_loaded) return const SizedBox.shrink();
    if (s == null) {
      return Row(
        children: [
          const Icon(Icons.warning_amber),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_restarting ? 'Starting the idle timer…' : 'The idle timer isn\'t running.'),
                Text(
                  _note == null
                      ? 'It has never started on this PC.'
                      : 'Latest from the idle timer:\n$_note',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _restarting
                ? null
                : () async {
                    setState(() => _restarting = true);
                    await IdleWatcher.restart();
                    await Future<void>.delayed(const Duration(seconds: 6));
                    if (mounted) setState(() => _restarting = false);
                  },
            child: const Text('Start it'),
          ),
        ],
      );
    }
    final front = '${s['front'] ?? ''}';
    final name = front.isEmpty ? 'nothing' : front.substring(front.lastIndexOf('\\') + 1);
    final launcher = s['launcher'] == true;
    final started = DateTime.tryParse('${s['started']}');
    final after = s['afterSeconds'] is int ? s['afterSeconds'] as int : 0;
    final (plugged, battery) = _screenOff;
    String? tooSoon;
    for (final (secs, power) in [(battery, 'on battery'), (plugged, 'plugged in')]) {
      if (secs != null && secs > 0 && secs <= after) {
        tooSoon ??=
            'Windows turns the screen off after ${_clock(secs)} $power, before the '
            'trailers would start at ${_clock(after)}. Choose a shorter "Start after", or a '
            'longer "Turn off my screen after" in Windows Settings > System > Power.';
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        'Idle timer running. No input for ${_clock(s['idleSeconds'])} '
        '(starts at ${_clock(s['afterSeconds'])}; keyboard/mouse ${_clock(s['keyboardMouseIdleSeconds'])}, '
        'controller ${_clock(s['controllerIdleSeconds'])}).\n'
        'In front: $name — ${launcher ? 'OK, trailers may start over it' : 'treated as a game, so trailers wait'}.'
        '${started == null ? '' : '\nLast started trailers: ${TimeOfDay.fromDateTime(started).format(context)}.'}'
        '${_note == null ? '' : '\nLatest from the idle timer:\n$_note'}'
        '${tooSoon == null ? '' : '\n⚠ $tooSoon'}',
        style: theme.textTheme.bodySmall,
      ),
    );
  }
}

/// 2000 → "2,000".
String _n(int n) {
  final s = '$n';
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}
