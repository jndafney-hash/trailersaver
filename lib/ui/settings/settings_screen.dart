import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_version.dart';
import '../../core/models/store.dart';
import '../../core/result.dart';
import '../../platform/android_bridge.dart';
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
import '../controller_navigation.dart';
import 'offline_screen.dart';
import '../../platform/app_home.dart';
import '../../platform/winhanced_links.dart';
import '../../services/app_log.dart';

/// First-run and settings screen.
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
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _apiKey = TextEditingController(text: widget.initial.steamApiKey);
  late final _steamId = TextEditingController(text: widget.initial.steamId);
  late final _esdePath = TextEditingController(text: widget.initial.esdePath);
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
  late bool _offlineHd = widget.initial.offlineHd;
  late int _offlineLimitGb = widget.initial.offlineLimitGb;
  late List<String> _monitors = [...widget.initial.monitors];
  late bool _fillScreen = widget.initial.fillScreen;
  late String _batterySaver = widget.initial.batterySaver;
  late bool _idleWatcher = widget.initial.idleWatcher;
  late final Future<List<Monitor>> _allMonitors = widget.listMonitors();
  bool _hideKey = true;
  late final Future<Map<Store, int>> _counts = widget.storeCounts();

  Settings get _current => widget.initial.copyWith(
    steamApiKey: _apiKey.text.trim(),
    steamId: _steamId.text.trim(),
    esdePath: _esdePath.text.trim(),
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

  /// Turns one monitor on or off. Never leaves none on: that means "main".
  void _setMonitor(List<Monitor> all, Monitor m, bool on) {
    final current = Monitors.pick(all, _monitors).map((x) => x.id).toSet();
    on ? current.add(m.id) : current.remove(m.id);
    if (current.isEmpty) return;
    setState(
      () => _monitors = [
        for (final x in all)
          if (current.contains(x.id)) x.id,
      ],
    );
    widget.onScreensChanged(_current);
  }

  void _setOffline({OfflineMode? mode, bool? hd, int? limitGb}) {
    setState(() {
      _offlineMode = mode ?? _offlineMode;
      _offlineHd = hd ?? _offlineHd;
      _offlineLimitGb = limitGb ?? _offlineLimitGb;
    });
    widget.onOfflineChanged(_current);
  }

  Future<void> _confirmWipe() async {
    final store = widget.offlineSync.store;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete saved trailers?'),
        content: Text(
          'This removes all ${store.count} saved trailers '
          '(${formatBytes(store.totalBytes)}) from this PC. Your settings and favorites '
          'stay. Trailers will still stream when you\'re online.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.offlineSync.wipe();
    if (mounted) _toast('Saved trailers deleted.');
  }

  void _setAppearance({AccentColor? accent, AppearanceMode? mode}) {
    setState(() {
      _accent = accent ?? _accent;
      _mode = mode ?? _mode;
    });
    widget.onAppearanceChanged(_current);
  }

  bool get _canStart => _esdeFound || widget.winhancedFound || _current.hasSteamAccount;

  static bool get _android => AndroidBridge.available;

  void _toast(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _start() {
    if (!_canStart) {
      _toast(
        _android
            ? 'ES-DE wasn\'t found yet. See "Library" below.'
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
      setState(() => _idleWatcher = false);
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
    setState(() => _idleWatcher = on);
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

  Future<void> _showLog(BuildContext context) async {
    final lines = await AppLog.tail(120);
    final starts = AppHome.startNotes();
    final scr = await WindowsScreensaver.currentPath();
    final scrFile = scr == null ? null : File(scr);
    if (!context.mounted) return;
    await _showText(
      context,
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

  Future<void> _findWinhancedLinks(BuildContext context) async {
    final progress = ValueNotifier<(String, double?)>(('Starting…', null));
    var cancelled = false;
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Finding Winhanced links'),
        content: SizedBox(
          width: 500,
          child: ValueListenableBuilder(
            valueListenable: progress,
            builder: (context, p, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: p.$2),
                const SizedBox(height: 12),
                Text(
                  p.$2 == null ? p.$1 : '${(p.$2! * 100).round()}%  ·  ${p.$1}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () {
              cancelled = true;
              progress.value = ('Stopping…', progress.value.$2);
            },
            child: const Text('Stop'),
          ),
        ],
      ),
    );
    final report = await WinhancedLinks.report(
      onProgress: (step, done) => progress.value = (step, done),
      cancelled: () => cancelled,
    );
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    await dialog;
    progress.dispose();
    if (context.mounted) await _showText(context, 'Winhanced links', report);
  }

  Future<void> _showText(BuildContext context, String title, String text) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 700,
          height: 500,
          child: SingleChildScrollView(
            reverse: true, // newest at the bottom, shown first
            child: SelectableText(
              text,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) Navigator.pop(context);
              _toast('Copied. Paste it into your message.');
            },
            child: const Text('Copy'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _changes.dispose();
    _apiKey.dispose();
    _steamId.dispose();
    _esdePath.dispose();
    super.dispose();
  }

  /// Bumped on every change, so open category pages redraw too.
  final _changes = ValueNotifier(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _changes.value++;
  }

  void _openTrailers() => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => OfflineScreen(
        sync: widget.offlineSync,
        onDownloadNow: () => widget.onDownloadNow(_current),
      ),
    ),
  );

  void _openSection(_Section section) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => _SectionPage(title: section.title, changes: _changes, build: section.build),
    ),
  );

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  /// The categories on the main page, in order. Each opens its own page.
  List<_Section> get _sections {
    final store = widget.offlineSync.store;
    return [
      _Section(
        Icons.video_library_outlined,
        'Library',
        [
          _android
              ? (_esdeFound ? 'ES-DE' : 'ES-DE not found yet')
              : widget.winhancedFound
              ? 'Winhanced'
              : _current.hasSteamAccount
              ? 'Steam account'
              : 'Not set up yet',
          'Show ${_showGames.label.toLowerCase()}',
        ].join(' · '),
        _library,
      ),
      _Section(
        Icons.sports_esports_outlined,
        'Systems',
        _disabledStores.isEmpty
            ? 'All stores and systems play'
            : '${_disabledStores.length} switched off',
        _systems,
      ),
      _Section(
        Icons.star_outline_rounded,
        'Favorites',
        '${widget.favorites.items.length} starred'
            '${_favoritesOnly ? ' · playing favorites only' : ''}',
        _favoritesPage,
      ),
      _Section(
        Icons.visibility_off_outlined,
        'Hidden games',
        widget.offlineSync.hidden.items.isEmpty
            ? 'Games you never want to see'
            : '${widget.offlineSync.hidden.items.length} hidden',
        _hiddenPage,
      ),
      _Section(
        Icons.download_for_offline_outlined,
        'Offline mode',
        _offlineMode == OfflineMode.off
            ? 'Off'
            : '${_offlineMode.label} · ${store.count} saved · ${formatBytes(store.totalBytes)}',
        _offline,
      ),
      _Section(
        Icons.key_outlined,
        widget.winhancedFound ? 'Steam account (optional)' : 'Steam account',
        _current.hasSteamAccount ? 'Set' : 'Not set',
        _steam,
      ),
      _Section(
        Icons.palette_outlined,
        'Appearance',
        '${_mode.label} · ${_accent.label}',
        _appearance,
      ),
      _Section(
        Icons.monitor_outlined,
        'Screens',
        '${_monitors.length <= 1 ? 'One monitor' : '${_monitors.length} monitors'} · '
            '${_fillScreen ? 'fill the screen' : 'whole picture'}',
        _screens,
      ),
      _Section(
        Icons.volume_up_outlined,
        'Sound',
        _soundOn ? 'On · ${_volume.round()}%' : 'Off',
        _sound,
      ),
      _Section(
        Icons.timer_outlined,
        'Play time',
        _playMinutes == 0 ? 'No limit' : 'Stop after $_playMinutes min',
        _playTime,
      ),
      _Section(Icons.battery_saver_outlined, 'Battery saver', switch (_batterySaver) {
        'on' => 'Always',
        'off' => 'Never',
        _ => 'When unplugged',
      }, _battery),
      if (_android)
        _Section(
          Icons.bedtime_outlined,
          'Screensaver',
          'Start TrailerSaver when idle',
          _androidSaver,
        )
      else if (WindowsScreensaver.isSupported)
        _Section(
          Icons.bedtime_outlined,
          'Screensaver',
          _idleWatcher
              ? 'Idle timer on · after $_screensaverMinutes min'
              : 'Start TrailerSaver when idle',
          _windowsSaver,
        ),
      _Section(
        Icons.build_outlined,
        'Troubleshooting',
        'Playback log${WinhancedLinks.isSupported && widget.winhancedFound ? ', Winhanced links' : ''}',
        _troubleshooting,
      ),
      _Section(Icons.system_update_outlined, 'Updates', 'Installed: ${AppVersion.label}', _updates),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('TrailerSaver', style: theme.textTheme.displaySmall),
                const SizedBox(height: 8),
                Text(
                  'Plays trailers of the games you own. Enter / Ⓐ / click plays the game '
                  'on screen, ◀ ▶ (arrows or D-pad) browse, Ⓨ or F adds a favorite, '
                  'any other key or button stops. In this menu a controller works too: D-pad to '
                  'move, Ⓐ to choose, Ⓑ to go back, LB / RB to jump between categories, '
                  '☰ Start to play.',
                  style: theme.textTheme.bodyMedium,
                ),
                if (widget.error != null) ...[
                  const SizedBox(height: 16),
                  Card(
                    color: theme.colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        widget.error!,
                        style: TextStyle(color: theme.colorScheme.onErrorContainer),
                      ),
                    ),
                  ),
                ],
                _UpdateBanner(updates: widget.updates, onInstall: widget.onInstallUpdate),
                const SizedBox(height: 24),
                FilledButton.icon(
                  autofocus: true,
                  icon: const Icon(Icons.play_arrow),
                  label: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Text('Start', style: TextStyle(fontSize: 18)),
                  ),
                  onPressed: _start,
                ),
                const SizedBox(height: 24),
                // Redraw the summaries when lists or saved trailers change.
                ListenableBuilder(
                  listenable: Listenable.merge([
                    widget.favorites,
                    widget.offlineSync.hidden,
                    widget.offlineSync.store,
                  ]),
                  builder: (context, _) => Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        _SectionTile(
                          icon: Icons.list_alt,
                          title: 'All trailers',
                          subtitle: 'Search games, retry downloads, delete or hide trailers',
                          onTap: _openTrailers,
                        ),
                        for (final s in _sections)
                          _SectionTile(
                            icon: s.icon,
                            title: s.title,
                            subtitle: s.summary,
                            onTap: () => _openSection(s),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Library ──────────────────────────────────────────────────────────
  List<Widget> _library(BuildContext context) => [
    if (_android)
      _EsdeSection(
        found: _esdeFound,
        esdeFolder: widget.esdeFolder,
        romFolder: widget.romFolder,
        path: _esdePath,
        onFind: () async {
          final found = await widget.onFindEsde?.call(_current) ?? false;
          if (!mounted) return;
          setState(() => _esdeFound = found);
          _toast(
            found
                ? 'ES-DE found. Press Start to play.'
                : 'ES-DE still not found. Check file access and the folder.',
          );
        },
      )
    else
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          widget.winhancedFound ? Icons.check_circle : Icons.info_outline,
          color: widget.winhancedFound ? Colors.green : null,
        ),
        title: Text(
          widget.winhancedFound ? 'Using your Winhanced library' : 'Winhanced not found on this PC',
        ),
        subtitle: Text(
          widget.winhancedFound
              ? 'Every store Winhanced knows about. Read-only: TrailerSaver never changes it.'
              : 'Enter a Steam account under "Steam account" to use your Steam library instead.',
        ),
      ),
    const SizedBox(height: 8),
    Text('Show games', style: Theme.of(context).textTheme.titleMedium),
    const SizedBox(height: 8),
    SegmentedButton<ShowGames>(
      segments: [for (final m in ShowGames.values) ButtonSegment(value: m, label: Text(m.label))],
      selected: {_showGames},
      onSelectionChanged: (v) => setState(() => _showGames = v.first),
    ),
    const SizedBox(height: 6),
    Text(
      '${_showGames.hint}. Games that aren\'t installed are tagged; Ⓐ opens their '
      'install page. Switch any time during trailers with D-pad up/down.',
      style: Theme.of(context).textTheme.bodyMedium,
    ),
    const SizedBox(height: 16),
    Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: () async {
          await widget.onClearCache();
          if (mounted) _toast('Cache cleared. Trailers will be looked up again on the next start.');
        },
        child: const Text('Refresh trailers (clear cache)'),
      ),
    ),
  ];

  // ── Systems ──────────────────────────────────────────────────────────
  List<Widget> _systems(BuildContext context) => [
    Text(
      'Choose which stores and systems play trailers.',
      style: Theme.of(context).textTheme.bodyMedium,
    ),
    FutureBuilder<Map<Store, int>>(
      future: _counts,
      builder: (context, snap) {
        final counts = snap.data ?? const <Store, int>{};
        final stores = widget.winhancedFound && counts.isNotEmpty
            ? Store.values.where(counts.containsKey).toList()
            : Store.values;
        return Column(
          children: [
            for (final store in stores)
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  counts[store] == null ? store.label : '${store.label}  (${counts[store]})',
                ),
                subtitle: store == Store.playstation
                    ? const Text(
                        'Plays on your PS5: Enter / Ⓐ opens Winhanced to start Remote Play',
                      )
                    : store == Store.emulated
                    ? Text(
                        _android
                            ? 'Games from ES-DE that have downloaded videos'
                            : 'Trailers need downloaded videos (ES-DE), coming later',
                      )
                    : null,
                value: !_disabledStores.contains(store),
                onChanged: (on) => setState(() {
                  _disabledStores = {..._disabledStores};
                  on ? _disabledStores.remove(store) : _disabledStores.add(store);
                }),
              ),
          ],
        );
      },
    ),
  ];

  // ── Favorites ────────────────────────────────────────────────────────
  List<Widget> _favoritesPage(BuildContext context) => [
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Favorites only'),
      subtitle: const Text('Play only trailers you starred with Ⓨ or F.'),
      value: _favoritesOnly,
      onChanged: (v) => setState(() => _favoritesOnly = v),
    ),
    _GameList(
      list: widget.favorites,
      icon: const Icon(Icons.star_rounded, color: Colors.amber),
      empty: 'No favorites yet. Press Ⓨ (or F) while a trailer plays.',
      removeLabel: 'Remove from favorites',
      removeIcon: Icons.close,
    ),
  ];

  // ── Hidden games ─────────────────────────────────────────────────────
  List<Widget> _hiddenPage(BuildContext context) => [
    Text(
      'Hidden games never play. Hiding doesn\'t delete a saved trailer, and deleting a '
      'trailer doesn\'t hide the game: do either in "All trailers".',
      style: Theme.of(context).textTheme.bodyMedium,
    ),
    const SizedBox(height: 12),
    Align(
      alignment: Alignment.centerLeft,
      child: FilledButton.tonalIcon(
        icon: const Icon(Icons.search),
        label: const Text('Find games to hide'),
        onPressed: _openTrailers,
      ),
    ),
    const SizedBox(height: 12),
    _GameList(
      list: widget.offlineSync.hidden,
      icon: const Icon(Icons.visibility_off_outlined),
      empty: 'No hidden games.',
      removeLabel: 'Unhide (play again)',
      removeIcon: Icons.visibility,
    ),
  ];

  // ── Offline mode ─────────────────────────────────────────────────────
  List<Widget> _offline(BuildContext context) {
    final theme = Theme.of(context);
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          icon: const Icon(Icons.list_alt),
          label: const Text('See all trailers'),
          onPressed: _openTrailers,
        ),
      ),
      const SizedBox(height: 16),
      Text(
        'Keep trailers on this PC so they play without internet. '
        'They save in the background while TrailerSaver plays, or '
        'press "Download now".',
        style: theme.textTheme.bodyMedium,
      ),
      const SizedBox(height: 12),
      SegmentedButton<OfflineMode>(
        segments: [
          for (final m in OfflineMode.values) ButtonSegment(value: m, label: Text(m.label)),
        ],
        selected: {_offlineMode},
        onSelectionChanged: (s) => _setOffline(mode: s.first),
      ),
      if (_offlineMode != OfflineMode.off) ...[
        const SizedBox(height: 12),
        Row(
          children: [
            const Expanded(child: Text('Quality')),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('HD')),
                ButtonSegment(value: false, label: Text('Smaller')),
              ],
              selected: {_offlineHd},
              onSelectionChanged: (s) => _setOffline(hd: s.first),
            ),
          ],
        ),
        Text(
          _offlineHd
              ? 'Best picture. Roughly 50–150 MB per trailer.'
              : 'About 480p. Roughly 10–30 MB per trailer, so many more fit.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Expanded(child: Text('Storage limit')),
            DropdownButton<int>(
              value: _offlineLimitGb,
              items: [
                for (final gb in const [1, 2, 5, 10, 20, 50, 100])
                  DropdownMenuItem(value: gb, child: Text('$gb GB')),
                const DropdownMenuItem(value: 0, child: Text('No limit')),
              ],
              onChanged: (v) => _setOffline(limitGb: v ?? 10),
            ),
          ],
        ),
      ],
      const SizedBox(height: 8),
      _OfflineStatus(
        sync: widget.offlineSync,
        limitGb: _offlineMode == OfflineMode.off ? null : _offlineLimitGb,
        onDownloadNow: _offlineMode == OfflineMode.off
            ? null
            : () => widget.onDownloadNow(_current),
        onWipe: _confirmWipe,
      ),
    ];
  }

  // ── Steam account ────────────────────────────────────────────────────
  List<Widget> _steam(BuildContext context) => [
    Text(
      widget.winhancedFound
          ? 'Only used if the Winhanced library can\'t be read.'
          : 'Needed to load your Steam games.',
      style: Theme.of(context).textTheme.bodyMedium,
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _apiKey,
      obscureText: _hideKey,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: 'Steam Web API key',
        helperText: 'Get one at steamcommunity.com/dev/apikey',
        border: const OutlineInputBorder(),
        suffixIcon: IconButton(
          tooltip: _hideKey ? 'Show' : 'Hide',
          icon: Icon(_hideKey ? Icons.visibility : Icons.visibility_off),
          onPressed: () => setState(() => _hideKey = !_hideKey),
        ),
      ),
    ),
    const SizedBox(height: 16),
    TextField(
      controller: _steamId,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(
        labelText: 'Steam ID or profile URL',
        helperText:
            'e.g. 76561198000000000 or steamcommunity.com/id/yourname. '
            'Your profile\'s "Game details" must be Public.',
        helperMaxLines: 2,
        border: OutlineInputBorder(),
      ),
    ),
  ];

  // ── Appearance ───────────────────────────────────────────────────────
  List<Widget> _appearance(BuildContext context) {
    final theme = Theme.of(context);
    return [
      SegmentedButton<AppearanceMode>(
        segments: [
          for (final m in AppearanceMode.values) ButtonSegment(value: m, label: Text(m.label)),
        ],
        selected: {_mode},
        onSelectionChanged: (s) => _setAppearance(mode: s.first),
      ),
      const SizedBox(height: 16),
      Text('Accent color', style: theme.textTheme.bodyMedium),
      const SizedBox(height: 8),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final a in AccentColor.values)
            Tooltip(
              message: a.label,
              child: InkResponse(
                onTap: () => _setAppearance(accent: a),
                radius: 24,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: a.color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      width: 3,
                      color: a == _accent ? theme.colorScheme.onSurface : Colors.transparent,
                    ),
                  ),
                  child: a == _accent ? const Icon(Icons.check, color: Colors.white) : null,
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 4),
      Text('Also used for the game name card on trailers.', style: theme.textTheme.bodySmall),
    ];
  }

  // ── Screens ──────────────────────────────────────────────────────────
  List<Widget> _screens(BuildContext context) {
    final theme = Theme.of(context);
    return [
      if (!_android)
        FutureBuilder<List<Monitor>>(
          future: _allMonitors,
          builder: (context, snap) {
            final all = snap.data ?? const <Monitor>[];
            if (all.length < 2) {
              return Text(
                snap.connectionState == ConnectionState.done
                    ? 'Trailers play on your monitor. Connect another and they can play on both.'
                    : 'Looking for monitors…',
                style: theme.textTheme.bodyMedium,
              );
            }
            final on = Monitors.pick(all, _monitors).map((m) => m.id).toSet();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Play trailers on these monitors. Each one shows its own '
                  'trailer; stopping one stops them all.',
                  style: theme.textTheme.bodyMedium,
                ),
                for (final (i, m) in all.indexed)
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.monitor),
                    title: Text(m.label(i)),
                    value: on.contains(m.id),
                    onChanged: (v) => _setMonitor(all, m, v),
                  ),
              ],
            );
          },
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Fill the screen'),
        subtitle: Text(
          _fillScreen
              ? 'On: no black bars. If a trailer\'s shape differs from the monitor '
                    '(e.g. ultrawide), its edges are cropped.'
              : 'Off: the whole trailer is shown, with black bars if needed.',
        ),
        value: _fillScreen,
        onChanged: (v) {
          setState(() => _fillScreen = v);
          widget.onScreensChanged(_current);
        },
      ),
      Row(
        children: [
          const Expanded(
            child: Text(
              'Skip trailer openings: start each trailer a few seconds in, '
              'past logos and black screens.',
            ),
          ),
          const SizedBox(width: 12),
          DropdownButton<int>(
            value: _skipIntro,
            items: [
              const DropdownMenuItem(value: 0, child: Text('Off')),
              for (final sec in const [3, 5, 8, 12])
                DropdownMenuItem(value: sec, child: Text('$sec s')),
            ],
            onChanged: (v) => setState(() => _skipIntro = v ?? 0),
          ),
        ],
      ),
    ];
  }

  // ── Sound ────────────────────────────────────────────────────────────
  List<Widget> _sound(BuildContext context) => [
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Play trailer sound'),
      subtitle: const Text('Off by default'),
      value: _soundOn,
      onChanged: (v) => setState(() => _soundOn = v),
    ),
    Row(
      children: [
        const Icon(Icons.volume_down),
        Expanded(
          child: Slider(
            value: _volume,
            max: 100,
            divisions: 20,
            label: '${_volume.round()}%',
            onChanged: _soundOn ? (v) => setState(() => _volume = v) : null,
          ),
        ),
        const Icon(Icons.volume_up),
      ],
    ),
  ];

  // ── Play time ────────────────────────────────────────────────────────
  List<Widget> _playTime(BuildContext context) => [
    Row(
      children: [
        const Expanded(
          child: Text(
            'Stop trailers after this long. The screen then goes '
            'black so your monitor can switch off as usual.',
          ),
        ),
        const SizedBox(width: 12),
        DropdownButton<int>(
          value: _playMinutes,
          items: [
            const DropdownMenuItem(value: 0, child: Text('No limit')),
            for (final m in const [5, 10, 15, 30, 45, 60, 90, 120])
              DropdownMenuItem(value: m, child: Text('$m min')),
          ],
          onChanged: (v) => setState(() => _playMinutes = v ?? 0),
        ),
      ],
    ),
  ];

  // ── Battery saver ────────────────────────────────────────────────────
  List<Widget> _battery(BuildContext context) => [
    SegmentedButton<String>(
      segments: const [
        ButtonSegment(value: 'auto', label: Text('When unplugged')),
        ButtonSegment(value: 'on', label: Text('Always')),
        ButtonSegment(value: 'off', label: Text('Never')),
      ],
      selected: {_batterySaver},
      onSelectionChanged: (s) {
        setState(() => _batterySaver = s.first);
        widget.onScreensChanged(_current);
      },
    ),
    const SizedBox(height: 8),
    Text(
      'Uses less power: plays trailers at lower quality, and pauses '
      'offline downloads and looking up new trailers. On a desktop PC '
      '"When unplugged" never kicks in.',
      style: Theme.of(context).textTheme.bodySmall,
    ),
  ];

  // ── Screensaver (Android) ────────────────────────────────────────────
  List<Widget> _androidSaver(BuildContext context) => [_AndroidScreensaverSection(toast: _toast)];

  // ── Screensaver (Windows) ────────────────────────────────────────────
  List<Widget> _windowsSaver(BuildContext context) => [
    Text(
      'Start TrailerSaver automatically when the PC is idle. '
      'Keep this folder where it is: Windows runs the app from here.',
      style: Theme.of(context).textTheme.bodyMedium,
    ),
    const SizedBox(height: 12),
    Row(
      children: [
        const Text('Start after'),
        const SizedBox(width: 12),
        DropdownButton<int>(
          value: _screensaverMinutes,
          items: [
            for (final m in const [1, 2, 3, 5, 10, 15, 20, 30, 45, 60])
              DropdownMenuItem(value: m, child: Text('$m min')),
          ],
          onChanged: (v) {
            setState(() => _screensaverMinutes = v ?? 5);
            // The idle timer reads it from saved settings.
            if (_idleWatcher) widget.onScreensChanged(_current);
          },
        ),
      ],
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Start over Winhanced and Xbox mode'),
      subtitle: const Text(
        'Starts the trailers by itself after the time above with no controller, '
        'keyboard or mouse use, even over Winhanced or Xbox mode (where '
        'Windows\' own screensaver never starts). Using the controller counts '
        'as activity and resets the timer. Does not start while a game is in '
        'front. Runs quietly in the background from sign-in; nothing needs to '
        'stay open.',
      ),
      value: _idleWatcher,
      onChanged: _setIdleWatcher,
    ),
    if (_idleWatcher) const _IdleStatus(),
    _heading(context, 'Windows screensaver'),
    Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        FilledButton.tonalIcon(
          icon: const Icon(Icons.desktop_windows),
          label: const Text('Use as my screensaver'),
          onPressed: _installScreensaver,
        ),
        OutlinedButton(onPressed: _disableScreensaver, child: const Text('Turn screensaver off')),
        TextButton(
          onPressed: WindowsScreensaver.openWindowsSettings,
          child: const Text('Open Windows screensaver settings'),
        ),
      ],
    ),
  ];

  // ── Troubleshooting ──────────────────────────────────────────────────
  List<Widget> _troubleshooting(BuildContext context) => [
    Text(
      'What TrailerSaver did lately: which trailers it tried, whether they '
      'played, and why any were skipped. Copy it to send it along with a problem.',
      style: Theme.of(context).textTheme.bodyMedium,
    ),
    const SizedBox(height: 12),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        icon: const Icon(Icons.receipt_long),
        label: const Text('Show playback log'),
        onPressed: () => _showLog(context),
      ),
    ),
    const SizedBox(height: 8),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        icon: const Icon(Icons.videocam_off_outlined),
        label: const Text('Trailers that didn\'t play'),
        onPressed: () async {
          final lines = await AppLog.problems();
          if (!context.mounted) return;
          await _showText(
            context,
            'Trailers that didn\'t play',
            lines.isEmpty
                ? 'None so far. Trailers that fail from now on are listed here, '
                      'with the reason.'
                : lines.join('\n\n'),
          );
        },
      ),
    ),
    if (WinhancedLinks.isSupported && widget.winhancedFound) ...[
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          icon: const Icon(Icons.link),
          label: const Text('Find Winhanced links'),
          onPressed: () => _findWinhancedLinks(context),
        ),
      ),
    ],
  ];

  // ── Updates ──────────────────────────────────────────────────────────
  List<Widget> _updates(BuildContext context) => [
    _UpdatesSection(updates: widget.updates, onInstall: widget.onInstallUpdate),
  ];
}

/// One category of the settings: its icon, title, one-line summary for
/// the main page, and what its own page shows.
class _Section {
  final IconData icon;
  final String title;
  final String summary;
  final List<Widget> Function(BuildContext) build;
  const _Section(this.icon, this.title, this.summary, this.build);
}

class _SectionTile extends StatefulWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SectionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  State<_SectionTile> createState() => _SectionTileState();
}

class _SectionTileState extends State<_SectionTile> {
  /// For LB/RB (controller_navigation.dart).
  final _focus = FocusNode(debugLabel: 'settings category');

  @override
  void initState() {
    super.initState();
    MenuSections.headers.add(_focus);
  }

  @override
  void dispose() {
    MenuSections.headers.remove(_focus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListTile(
    focusNode: _focus,
    leading: Icon(widget.icon),
    title: Text(widget.title),
    subtitle: Text(widget.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
    trailing: const Icon(Icons.chevron_right),
    onTap: widget.onTap,
  );
}

/// A settings category's own page. Redraws when [changes] ticks (the
/// settings live in the main page), Esc / Ⓑ goes back, and the first item
/// takes focus so a controller can start moving right away.
class _SectionPage extends StatefulWidget {
  final String title;
  final Listenable changes;
  final List<Widget> Function(BuildContext) build;

  const _SectionPage({required this.title, required this.changes, required this.build});

  @override
  State<_SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<_SectionPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final scope = FocusScope.of(context);
      if (scope.focusedChild == null) scope.nextFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
      },
      child: Scaffold(
        appBar: AppBar(
          // Reached with Esc / Ⓑ; skipping it lets focus start on the content.
          leading: const ExcludeFocus(child: BackButton()),
          title: Text(widget.title),
        ),
        body: ListenableBuilder(
          listenable: widget.changes,
          builder: (context, _) => Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(32, 16, 32, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: widget.build(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Favorites or hidden games, each with a button to take it off the list.
class _GameList extends StatelessWidget {
  final FavoritesStore list;
  final Widget icon;
  final String empty;
  final String removeLabel;
  final IconData removeIcon;

  const _GameList({
    required this.list,
    required this.icon,
    required this.empty,
    required this.removeLabel,
    required this.removeIcon,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: list,
      builder: (context, _) {
        final items = list.items;
        if (items.isEmpty) {
          return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(empty));
        }
        return Card(
          child: Column(
            children: [
              for (final f in items)
                ListTile(
                  dense: true,
                  leading: icon,
                  title: Text(f.title),
                  subtitle: Text(f.system),
                  trailing: IconButton(
                    tooltip: removeLabel,
                    icon: Icon(removeIcon),
                    onPressed: () => list.remove(f.key),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// "Saved: 12 trailers · 845 MB of 10 GB", what's happening now, and the
/// Download now / Stop / Delete buttons.
class _OfflineStatus extends StatelessWidget {
  final OfflineSync sync;

  /// Storage limit shown in the meter; null when offline mode is off.
  final int? limitGb;
  final VoidCallback? onDownloadNow;
  final VoidCallback onWipe;

  const _OfflineStatus({
    required this.sync,
    required this.limitGb,
    required this.onDownloadNow,
    required this.onWipe,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([sync, sync.store]),
      builder: (context, _) {
        final store = sync.store;
        final used = store.totalBytes;
        final limit = limitGb;
        final limitBytes = limit == null || limit == 0 ? null : limit * 1000 * 1000 * 1000;
        final scanning = sync.scanning;
        final progress = sync.progress;
        final left = progress.total - progress.saved - progress.failed;
        final looking =
            scanning != null &&
            (scanning.status == CatalogStatus.findingTrailers ||
                scanning.status == CatalogStatus.loadingLibrary);
        final activity = [
          if (sync.current != null) 'Saving ${sync.current}…',
          if (sync.current == null &&
              progress.total == 0 &&
              scanning != null &&
              (scanning.status == CatalogStatus.findingTrailers ||
                  scanning.status == CatalogStatus.loadingLibrary))
            'Looking for trailers… ${_n(scanning.checkedGames)} of ${_n(scanning.totalGames)} games',
          if (sync.full)
            'Storage limit reached: new trailers aren\'t being saved. '
                'Raise the limit or delete some.',
          if (sync.savedCount > 0 || sync.failedCount > 0)
            'This session: ${sync.savedCount} saved'
                '${sync.failedCount > 0 ? ', ${sync.failedCount} couldn\'t be saved' : ''}.',
        ];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.sd_storage_outlined),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        store.count == 0
                            ? 'No trailers saved on this PC'
                            : 'Saved: ${store.count} trailer${store.count == 1 ? '' : 's'} · '
                                  '${formatBytes(used)}'
                                  '${limitBytes == null ? '' : ' of $limit GB'}',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                if (limitBytes != null) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: (used / limitBytes).clamp(0, 1)),
                  const SizedBox(height: 2),
                  Text('Storage used', style: theme.textTheme.labelSmall),
                ],
                if (progress.total > 0) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Trailers downloaded: ${_n(progress.saved)} of ${_n(progress.total)}'
                    '${left > 0 ? ' · ${_n(left)} to go' : ' · all done'}'
                    '${progress.failed > 0 ? ' · ${_n(progress.failed)} can\'t be saved' : ''}',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      minHeight: 10,
                      value: ((progress.saved + progress.failed) / progress.total).clamp(0, 1),
                    ),
                  ),
                  if (looking) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Still checking your library (${_n(scanning.checkedGames)} of '
                      '${_n(scanning.totalGames)} games), so the total may grow.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
                for (final line in activity) ...[
                  const SizedBox(height: 6),
                  Text(line, style: theme.textTheme.bodySmall),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    if (sync.busy)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.stop),
                        label: const Text('Stop'),
                        onPressed: sync.stop,
                      )
                    else
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.download),
                        label: const Text('Download now'),
                        onPressed: onDownloadNow,
                      ),
                    TextButton.icon(
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete saved trailers'),
                      onPressed: store.count == 0 && !sync.busy ? null : onWipe,
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Shown at the top of settings when a newer build is out.
class _UpdateBanner extends StatelessWidget {
  final Updates updates;
  final Future<void> Function() onInstall;
  const _UpdateBanner({required this.updates, required this.onInstall});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final info = updates.available;
        if (info == null || updates.state != UpdateState.available || !updates.supported) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Card(
            color: theme.colorScheme.primaryContainer,
            child: ListTile(
              leading: Icon(Icons.system_update, color: theme.colorScheme.onPrimaryContainer),
              title: Text(
                'Update available (build ${info.build})',
                style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
              ),
              subtitle: info.notes.isEmpty
                  ? null
                  : Text(
                      info.notes,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
                    ),
              trailing: FilledButton(onPressed: onInstall, child: const Text('Update now')),
            ),
          ),
        );
      },
    );
  }
}

class _UpdatesSection extends StatelessWidget {
  final Updates updates;
  final Future<void> Function() onInstall;
  const _UpdatesSection({required this.updates, required this.onInstall});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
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
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Installed: ${AppVersion.label}', style: theme.textTheme.bodyMedium),
            if (updates.lastResult case (final ok, final message)) ...[
              const SizedBox(height: 6),
              Text(
                ok
                    ? '✓ $message'
                    : '$message\nYou can also download the zip from GitHub and copy '
                          'it over the TrailerSaver folder.',
                style: TextStyle(color: ok ? Colors.green : theme.colorScheme.error),
              ),
            ],
            if (updates.installPath != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text('Folder: ${updates.installPath}', style: theme.textTheme.bodySmall),
                  ),
                  if (updates.openFolder != null)
                    TextButton(onPressed: updates.openFolder, child: const Text('Open folder')),
                ],
              ),
            ],
            if (updates.locationProblem != null) ...[
              const SizedBox(height: 6),
              Text(updates.locationProblem!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            if (status != null) ...[
              const SizedBox(height: 6),
              Text(
                status,
                style: updates.state == UpdateState.error
                    ? TextStyle(color: theme.colorScheme.error)
                    : theme.textTheme.bodyMedium,
              ),
            ],
            if (updates.state == UpdateState.downloading) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: updates.progress == 0 ? null : updates.progress),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: const Text('Check for updates'),
                  onPressed: busy ? null : updates.check,
                ),
                if (info != null &&
                    updates.supported &&
                    (updates.state == UpdateState.available || updates.state == UpdateState.error))
                  FilledButton.icon(
                    icon: const Icon(Icons.system_update),
                    label: Text(updates.state == UpdateState.error ? 'Try again' : 'Update now'),
                    onPressed: onInstall,
                  ),
              ],
            ),
            if (updates.readLog != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.article_outlined),
                  label: const Text('Show update log'),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Update log'),
                      content: SingleChildScrollView(
                        child: SelectableText(
                          updates.readLog!(),
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                        ),
                      ),
                      actions: [
                        TextButton(
                          autofocus: true,
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              'Your settings, favorites and saved trailers are kept when updating.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        );
      },
    );
  }
}

/// Android: finding ES-DE, the permissions it needs, and DroidDeck.
class _EsdeSection extends StatefulWidget {
  final bool found;
  final String? esdeFolder;
  final String? romFolder;
  final TextEditingController path;
  final Future<void> Function() onFind;
  const _EsdeSection({
    required this.found,
    required this.esdeFolder,
    required this.romFolder,
    required this.path,
    required this.onFind,
  });

  @override
  State<_EsdeSection> createState() => _EsdeSectionState();
}

class _EsdeSectionState extends State<_EsdeSection> with WidgetsBindingObserver {
  bool? _fileAccess;
  bool? _romAccess;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void didUpdateWidget(_EsdeSection old) {
    super.didUpdateWidget(old);
    if (old.romFolder != widget.romFolder) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Android's permission pages: check again (and look for ES-DE
  /// if file access was just allowed).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final hadAccess = _fileAccess;
    _refresh().then((_) {
      if (hadAccess == false && _fileAccess == true && !widget.found) widget.onFind();
    });
  }

  Future<void> _refresh() async {
    final files = await AndroidBridge.hasFileAccess();
    final rom = widget.romFolder;
    final roms = rom == null ? null : await AndroidBridge.hasFolderAccess(rom);
    if (mounted) {
      setState(() {
        _fileAccess = files;
        _romAccess = roms;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            widget.found ? Icons.check_circle : Icons.info_outline,
            color: widget.found ? Colors.green : null,
          ),
          title: Text(widget.found ? 'Using ES-DE' : 'ES-DE not found yet'),
          subtitle: Text(
            widget.found
                ? 'Games with downloaded videos, from ${widget.esdeFolder}. '
                      'Read-only: TrailerSaver never changes ES-DE.'
                : 'TrailerSaver plays the videos ES-DE downloaded for your games.',
          ),
        ),
        if (_fileAccess == false) ...[
          Text(
            'TrailerSaver needs "All files access" to read ES-DE and your ROMs.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.folder_open),
            label: const Text('Allow file access'),
            onPressed: AndroidBridge.requestFileAccess,
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: widget.path,
          decoration: const InputDecoration(
            labelText: 'ES-DE folder (optional)',
            hintText: 'Leave empty to find it, e.g. /storage/emulated/0/ES-DE',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.search),
            label: const Text('Look for ES-DE again'),
            onPressed: widget.onFind,
          ),
        ),
        if (widget.found && widget.romFolder != null) ...[
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              _romAccess == true ? Icons.check_circle : Icons.lock_outline,
              color: _romAccess == true ? Colors.green : null,
            ),
            title: Text(
              _romAccess == true
                  ? 'Emulators can open your ROMs folder'
                  : 'Allow emulators to open your ROMs folder',
            ),
            subtitle: Text(
              'Some emulators (like Cemu) are given games through '
              'Android\'s folder access. Pick ${widget.romFolder} and tap "Use this folder".',
            ),
          ),
          if (_romAccess != true)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.lock_open),
                label: const Text('Allow ROMs folder access'),
                onPressed: () async {
                  await AndroidBridge.requestFolderAccess(widget.romFolder!);
                  await _refresh();
                },
              ),
            ),
        ],
        const SizedBox(height: 12),
        Text(
          'Steam and other PC games: in DroidDeck, turn on "Frontend files" and point it '
          'at a folder ES-DE reads (for example ROMs/steam). Their trailers come from '
          'the Steam store and Ⓐ starts them through DroidDeck.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Android: TrailerSaver as the system screensaver, and when it starts.
class _AndroidScreensaverSection extends StatefulWidget {
  final void Function(String) toast;
  const _AndroidScreensaverSection({required this.toast});

  @override
  State<_AndroidScreensaverSection> createState() => _AndroidScreensaverSectionState();
}

class _AndroidScreensaverSectionState extends State<_AndroidScreensaverSection>
    with WidgetsBindingObserver {
  ScreensaverInfo? _info;

  /// A choice waiting for "Modify system settings" to be allowed.
  int? _pendingMinutes;

  static const _choices = [1, 2, 3, 5, 10, 15, 30];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Android's settings: show what changed, and apply a "Start
  /// after" choice that was waiting for permission.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _refresh().then((_) {
      final pending = _pendingMinutes;
      if (pending != null && (_info?.canSetTimeout ?? false)) _setMinutes(pending);
    });
  }

  Future<void> _refresh() async {
    final info = await AndroidBridge.screensaverInfo();
    if (mounted) setState(() => _info = info);
  }

  Future<void> _setMinutes(int minutes) async {
    final ok = await AndroidBridge.setScreenTimeout(minutes);
    if (!mounted) return;
    if (ok) {
      _pendingMinutes = null;
      widget.toast('The screensaver starts after $minutes min idle (while charging).');
      await _refresh();
    } else {
      _pendingMinutes = minutes;
      widget.toast('Allow "Modify system settings" for TrailerSaver, then come back.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = _info;
    final chosen = info?.chosen;
    final current = info?.timeoutMinutes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Android can start TrailerSaver by itself when the handheld sits idle. '
          'Android only starts screensavers while charging or docked, not on battery; '
          'on battery, open TrailerSaver and press Start.',
          style: theme.textTheme.bodyMedium,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            chosen == true ? Icons.check_circle : Icons.looks_one_outlined,
            color: chosen == true ? Colors.green : null,
          ),
          title: Text(
            chosen == true
                ? 'TrailerSaver is your screen saver'
                : 'Choose TrailerSaver as the screen saver',
          ),
          subtitle: const Text(
            'In Android\'s "Screen saver" page: pick TrailerSaver, turn it on, '
            'and set "When to start" to "While charging" (or "Either").',
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            icon: const Icon(Icons.settings),
            label: const Text('Open screen saver settings'),
            onPressed: AndroidBridge.openScreensaverSettings,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Icon(Icons.looks_two_outlined),
            const SizedBox(width: 16),
            const Expanded(child: Text('Start after')),
            DropdownButton<int>(
              value: _choices.contains(current) ? current : null,
              hint: Text(current == null ? 'Choose' : '$current min'),
              items: [for (final m in _choices) DropdownMenuItem(value: m, child: Text('$m min'))],
              onChanged: (m) {
                if (m != null) _setMinutes(m);
              },
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'This is Android\'s screen timeout: on battery the screen just turns off after '
          'this long, as usual. The first time, Android asks you to allow TrailerSaver to '
          '"Modify system settings". To try the screensaver now, use "Start now" in '
          'Android\'s screen saver page.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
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
