import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'core/app_version.dart';
import 'core/cache/json_cache.dart';
import 'core/net/http_fetcher.dart';
import 'core/net/rate_limiter.dart';
import 'core/library_source.dart';
import 'core/models/game.dart';
import 'core/models/store.dart';

import 'package:flutter/services.dart' show KeyDownEvent, rootBundle;

import 'platform/android_bridge.dart';
import 'platform/android_updater.dart';
import 'platform/app_home.dart';
import 'platform/app_updater.dart';
import 'platform/controller.dart';
import 'platform/extra_monitors.dart';
import 'platform/monitors.dart';
import 'platform/power.dart';
import 'platform/steam_paths.dart';
import 'platform/winhanced_paths.dart';
import 'platform/window.dart';
import 'services/app_log.dart';
import 'services/catalog.dart';
import 'services/connectivity.dart';
import 'services/fallback_library_source.dart';
import 'services/favorites_store.dart';
import 'services/launcher.dart';
import 'services/offline_store.dart';
import 'services/offline_sync.dart';
import 'services/player_input.dart';
import 'services/recent_store.dart';
import 'services/launch_times.dart';
import 'services/settings_store.dart';
import 'services/updates.dart';
import 'sources/esde/esde_library_source.dart';
import 'sources/steam/steam_library_source.dart';
import 'sources/steam/steam_local_library.dart';
import 'sources/winhanced/winhanced_db.dart';
import 'sources/winhanced/winhanced_library_source.dart';
import 'trailers/steam_store/steam_reviews.dart';
import 'trailers/steam_store/steam_search_trailer_provider.dart';
import 'trailers/steam_store/steam_store_trailer_provider.dart';
import 'ui/app_theme.dart';
import 'ui/focus_ring.dart';
import 'ui/player/player_screen.dart';
import 'ui/settings/settings_screen.dart';

/// Long-lived objects, created once in main().
class AppServices {
  final HttpFetcher fetcher;
  final SettingsStore settingsStore;
  final FavoritesStore favorites;
  final Launcher launcher;
  final JsonCache steamLibraryCache;
  final JsonCache steamTrailerCache;
  final JsonCache steamMatchCache;

  /// Shared by every Steam store request so the rate limit holds globally.
  final RateLimiter steamStoreLimiter;

  /// Winhanced's library.db, if Winhanced is installed here.
  final String? winhancedDbPath;

  /// Trailers kept on this PC, and the background saver.
  final OfflineStore offlineStore;
  final OfflineSync offlineSync;

  final Updates updates;

  AppServices._(
    this.fetcher,
    this.settingsStore,
    this.favorites,
    this.launcher,
    this.steamLibraryCache,
    this.steamTrailerCache,
    this.steamMatchCache,
    this.steamStoreLimiter,
    this.winhancedDbPath,
    this.offlineStore,
    this.offlineSync,
    this.updates,
  ) {
    // Game pictures on "See all trailers": Steam games by id, others by the
    // Steam match their trailer came from (cached, no extra lookups).
    offlineSync.steamAppId = (key, title) {
      if (key.startsWith('${Store.steam.name}:')) return key.substring(Store.steam.name.length + 1);
      final v = steamMatchCache.getStale(SteamSearchTrailerProvider.matchKeyFor(title));
      return v is String && v.isNotEmpty ? v : null;
    };
  }

  /// [extraCopy]: this is a copy playing on another monitor.
  static Future<AppServices> create(Directory cacheDir, {bool extraCopy = false}) async {
    final favorites = FavoritesStore();
    await favorites.load();
    final hidden = FavoritesStore(prefsKey: FavoritesStore.hiddenKey);
    await hidden.load();
    final client = http.Client();
    final fetcher = HttpFetcher(client);
    final offline = await OfflineStore.open(cacheDir, client, cleanup: !extraCopy);
    return AppServices._(
      fetcher,
      SettingsStore(),
      favorites,
      Launcher(),
      await JsonCache.open(cacheDir, 'steam_library'),
      await JsonCache.open(cacheDir, 'steam_trailers'),
      await JsonCache.open(cacheDir, 'steam_title_matches'),
      // Extra copies look up trailers more slowly so that, together, all
      // copies stay within the Steam store's limit.
      RateLimiter(Duration(milliseconds: extraCopy ? 5000 : 1600)),
      winhancedLibraryPath(),
      offline,
      OfflineSync(offline, favorites, hidden),
      Updates(
        fetcher: fetcher,
        currentBuild: AppVersion.build,
        installer: AppUpdater.isSupported
            ? AppUpdater.install
            : AndroidUpdater.isSupported
            ? AndroidUpdater.install
            : null,
        requireApk: Platform.isAndroid,
        installPath: AppUpdater.isSupported ? AppUpdater.installDir.path : null,
        locationProblem: AppUpdater.locationProblem(),
        lastResult: extraCopy ? null : AppUpdater.lastResult(),
        openFolder: AppUpdater.isSupported ? AppUpdater.openFolder : null,
      ),
    );
  }

  /// The library as "Download now" should see it: favorites mode looks
  /// only at favorites (whatever their system); all-games mode at what
  /// would play.
  Catalog buildOfflineCatalog(Settings s) => buildCatalog(
    OfflineMode.byName(s.offlineMode) == OfflineMode.favorites
        ? s.copyWith(favoritesOnly: true, discoveryMode: true, disabledStores: {})
        : s,
  );

  Future<bool> checkOnline() => isOnline(fetcher.client);

  /// Battery saver in effect right now (always on, or unplugged on auto).
  static bool saving(Settings s) => switch (s.batterySaver) {
    'on' => true,
    'off' => false,
    _ => Power.onBattery(),
  };

  /// ES-DE on this device (Android), once found.
  EsdeLibrarySource? esde;
  String? _esdeKey;

  /// Looks for ES-DE: the folder set in settings, else `ES-DE` at the top
  /// of internal storage or an SD card. Needs "All files access".
  Future<void> findEsde(Settings s) async {
    if (!Platform.isAndroid) return;
    if (!await AndroidBridge.hasFileAccess()) {
      esde = null;
      _esdeKey = null;
      return;
    }
    final roots = await AndroidBridge.storageRoots();
    String? dir;
    var root = roots.first;
    final custom = s.esdePath.trim();
    if (custom.isNotEmpty) {
      dir = custom.endsWith('/') ? custom.substring(0, custom.length - 1) : custom;
      root = roots.firstWhere((r) => dir!.startsWith(r), orElse: () => roots.first);
    } else {
      for (final r in roots) {
        if (EsdePaths.looksLikeEsde('$r/ES-DE')) {
          dir = '$r/ES-DE';
          root = r;
          break;
        }
      }
    }
    if (dir == null || !EsdePaths.looksLikeEsde(dir)) {
      esde = null;
      _esdeKey = null;
      return;
    }
    if (_esdeKey == dir && esde != null) return;
    _esdeKey = dir;
    esde = EsdeLibrarySource(
      paths: EsdePaths.fromDir(dir, storageRoot: root),
      bundledSystems: await rootBundle.loadString('assets/esde/es_systems.xml'),
      bundledFindRules: await rootBundle.loadString('assets/esde/es_find_rules.xml'),
      installed: AndroidBridge.installedPackages,
    );
  }

  bool get hasEsde => esde != null;

  bool get hasWinhanced {
    final p = winhancedDbPath;
    return p != null && WinhancedDb.exists(p);
  }

  WinhancedLibrarySource? get winhanced =>
      hasWinhanced ? WinhancedLibrarySource(dbPath: winhancedDbPath!) : null;

  /// Something to load games from: Winhanced, or a Steam account.
  bool canStart(Settings s) => hasEsde || hasWinhanced || s.hasSteamAccount;

  /// Library sources in order of preference: Winhanced (every store), then
  /// the Steam Web API if Winhanced can't be read. New sources go here
  /// (see CLAUDE.md).
  LibrarySource librarySource(Settings settings) => FallbackLibrarySource([
    ?esde,
    ?winhanced,
    if (settings.hasSteamAccount)
      SteamLibrarySource(
        local: SteamLocalLibrary(findSteamRoot: findSteamRoot),
        fetcher: fetcher,
        cache: steamLibraryCache,
        apiKey: settings.steamApiKey,
        steamIdInput: settings.steamId,
      ),
  ]);

  Catalog buildCatalog(Settings settings) {
    final steamStore = SteamStoreTrailerProvider(
      fetcher: fetcher,
      cache: steamTrailerCache,
      limiter: steamStoreLimiter,
    );
    return Catalog(
      // Every game is in the catalog; the player picks by "Show games"
      // (switchable during trailers).
      discoveryMode: true,
      disabledStores: settings.disabledStores,
      onlyKeys: settings.favoritesOnly ? favorites.keys : null,
      savedTrailer: (g) => offlineStore[g.key]?.asTrailer,
      holdLookups: () => saving(settings),
      sources: [librarySource(settings)],
      providers: [
        steamStore,
        SteamSearchTrailerProvider(
          store: steamStore,
          fetcher: fetcher,
          cache: steamMatchCache,
          limiter: steamStoreLimiter,
        ),
      ],
    );
  }

  Future<void> clearCaches() async {
    await steamLibraryCache.clear();
    await steamTrailerCache.clear();
    await steamMatchCache.clear();
  }

  Future<void> flush() async {
    await steamLibraryCache.flush();
    await steamTrailerCache.flush();
    await steamMatchCache.flush();
  }
}

class TrailerSaverApp extends StatefulWidget {
  final AppServices services;

  /// Started as a screensaver (`/s` or `--play`): go straight to the player
  /// and quit the app on any input, instead of returning to settings.
  final bool screensaverMode;

  /// Playing on an extra monitor for the main TrailerSaver: no settings,
  /// no controller, no downloads; quits when done (see [ExtraMonitors]).
  final bool extraCopy;

  const TrailerSaverApp({
    super.key,
    required this.services,
    required this.screensaverMode,
    this.extraCopy = false,
  });

  @override
  State<TrailerSaverApp> createState() => _TrailerSaverAppState();
}

class _TrailerSaverAppState extends State<TrailerSaverApp> {
  Settings? _settings;
  Catalog? _catalog;
  String? _error;

  AppServices get _s => widget.services;

  @override
  void initState() {
    super.initState();
    Power.startWatching();
    _s.settingsStore.load().then((settings) async {
      if (widget.screensaverMode) AppLog.note('Settings loaded');
      await _s.findEsde(settings);
      if (!widget.extraCopy) AppHome.settle(settings);
      _s.offlineSync.configure(settings);
      _s.offlineSync.paused = () => AppServices.saving(_settings ?? settings);
      if (!widget.extraCopy) _s.offlineSync.pruneUnwanted(); // unstarred since last time
      // Not as a screensaver: the trailers playing need the bandwidth.
      if (!widget.extraCopy && !widget.screensaverMode) _checkForNewTrailers(settings);
      setState(() => _settings = settings);
      if (widget.screensaverMode) {
        AppLog.note('Libraries checked (can start: ${_s.canStart(settings)})');
        if (_s.canStart(settings)) {
          _start(settings);
        } else {
          AppLog.note('Screensaver: nothing to play yet (no library found); closing');
          AppWindow.quit();
        }
      } else {
        _s.updates.check();
      }
    });
  }

  bool _online = true;

  void _quitWaiting(String why) {
    AppLog.note('Closed while starting: $why');
    AppWindow.quit();
  }

  final _extra = ExtraMonitors();

  /// Recently played games, loaded in the background (never waited for).
  final _recent = RecentStore()..load();
  final _launchTimes = LaunchTimes()..load();
  final _scrolled = ValueNotifier<int>(0);

  Future<void> _start(Settings settings) async {
    if (_catalog != null) return;
    if (!widget.extraCopy) await _s.settingsStore.save(settings);
    _s.offlineSync.configure(settings);
    // Without internet, only trailers saved on this PC can play. Don't wait
    // long: right after the screen wakes, Wi-Fi can take a while.
    _online = await _s.checkOnline().timeout(const Duration(seconds: 3), onTimeout: () => false);
    AppLog.note('Starting trailers (internet: ${_online ? 'yes' : 'no'})');
    final catalog = _s.buildCatalog(settings)..addListener(_onCatalogChanged);
    setState(() {
      _settings = settings;
      _error = null;
      _catalog = catalog;
    });
    if (!widget.extraCopy) {
      final monitors = Monitors.pick(await Monitors.all(), settings.monitors);
      await AppWindow.setFullScreen(true, monitor: monitors.firstOrNull);
      if (monitors.length > 1) {
        await _extra.start(
          monitors.sublist(1),
          onEnded: (launched) {
            launched ? _quitAfterLaunch() : _stop();
          },
        );
        // The new windows took focus; keys should still reach this one.
        Timer(const Duration(seconds: 3), AppWindow.focus);
      }
      // Save trailers in the background while they play (offline mode).
      if (_online) _s.offlineSync.watch(catalog);
    }
    catalog.load();
  }

  /// Each time TrailerSaver opens: look through the library and save the
  /// trailers of games that are new (or not saved yet), in the background,
  /// so they play instantly later. Follows the Offline mode setting.
  Future<void> _checkForNewTrailers(Settings settings) async {
    if (OfflineMode.byName(settings.offlineMode) == OfflineMode.off) return;
    if (!_s.canStart(settings)) return;
    if (!await _s.checkOnline()) return;
    if (_s.offlineSync.busy) return;
    _s.offlineSync.downloadNow(_s.buildOfflineCatalog(settings));
  }

  /// Settings changed under "Offline mode": apply them right away.
  Future<void> _offlineChanged(Settings s) async {
    _settings = s;
    await _s.settingsStore.save(s);
    _s.offlineSync.configure(s);
    await _s.offlineSync.pruneUnwanted();
  }

  Future<void> _downloadNow(Settings s) async {
    await _offlineChanged(s);
    _s.offlineSync.downloadNow(_s.buildOfflineCatalog(s));
  }

  Future<void> _installUpdate() async {
    await _s.updates.install();
    if (_s.updates.state == UpdateState.installing) {
      _s.offlineSync.stop();
      await _s.flush();
      await AppWindow.quit();
      exit(0); // make sure nothing keeps the files locked for the updater
    }
  }

  /// If nothing at all could be loaded, go back to settings and say why.
  void _onCatalogChanged() {
    final c = _catalog;
    if (c == null || widget.screensaverMode) return;
    if (c.status == CatalogStatus.failed) _stop(error: c.message);
  }

  Future<void> _stop({String? error}) async {
    // As a screensaver: vanish first, tidy up unseen, then end at once.
    final clock = Stopwatch()..start();
    if (widget.screensaverMode) {
      await AppWindow.hideNow();
      AppLog.note('  Hidden after ${clock.elapsedMilliseconds} ms');
    }
    final c = _catalog;
    c?.removeListener(_onCatalogChanged);
    setState(() {
      _catalog = null;
      _error = error;
    });
    c?.dispose();
    _extra.stopAll();
    if (widget.extraCopy) exit(0);
    // Saving caches is normally quick; never let it hold up closing.
    await _s.flush().timeout(const Duration(milliseconds: 1500), onTimeout: () {});
    if (widget.screensaverMode) {
      AppLog.note('  Closed after ${clock.elapsedMilliseconds} ms');
      await AppLog.settle();
      await AppWindow.quitNow();
    } else {
      // Back to the settings: they fill the screen too.
      await AppWindow.menuFullScreen();
    }
  }

  late final _reviews = SteamReviews(
    fetcher: _s.fetcher,
    cache: _s.steamTrailerCache,
    limiter: _s.steamStoreLimiter,
  );

  /// Steam rating for the info card: Steam games by id, others by the Steam
  /// match found for their trailer (no extra searching).
  Future<SteamRating?> _ratingFor(Game game) async {
    final id = game.store == Store.steam
        ? game.id
        : SteamSearchTrailerProvider.cachedAppId(_s.steamMatchCache, game);
    if (id == null || int.tryParse(id) == null) return null;
    return _reviews.ratingFor(id);
  }

  Future<SteamDetails?> _detailsFor(Game game) async {
    final id = game.store == Store.steam
        ? game.id
        : SteamSearchTrailerProvider.cachedAppId(_s.steamMatchCache, game);
    if (id == null || int.tryParse(id) == null) return null;
    return _reviews.detailsFor(id);
  }

  /// View + Menu during trailers: back to settings. As a screensaver there
  /// are no settings in this copy, so open the normal app, then close.
  Future<void> _openSettings() async {
    if (widget.screensaverMode && await AppHome.openSettingsWindow()) {
      _extra.stopAll();
      _catalog?.dispose();
      await Future.wait([_s.flush(), AppWindow.handOverAfterLaunch()]);
      await AppWindow.quit();
      return;
    }
    await _stop();
  }

  Future<void> _quitAfterLaunch() async {
    _extra.stopAll();
    if (widget.extraCopy) exit(ExtraMonitors.launchedExitCode);
    _catalog?.dispose();
    await Future.wait([_s.flush(), AppWindow.handOverAfterLaunch()]); // no-op if the player did it
    await AppWindow.quit();
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    final catalog = _catalog;
    return MaterialApp(
      title: 'TrailerSaver',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(AccentColor.byName(settings?.accentColor), Brightness.light),
      darkTheme: buildTheme(AccentColor.byName(settings?.accentColor), Brightness.dark),
      // The player is always dark; the theme mode only affects settings.
      themeMode: catalog != null
          ? ThemeMode.dark
          : AppearanceMode.byName(settings?.appearanceMode).themeMode,
      home: settings == null || (catalog == null && widget.screensaverMode)
          // As a screensaver, never show settings (they can't be left with
          // the usual "any button" there): black until the trailers start,
          // and any input quits.
          ? _ScreensaverWaiting(active: widget.screensaverMode, onInput: _quitWaiting)
          : catalog != null
          ? PlayerScreen(
              key: ObjectKey(catalog),
              catalog: catalog,
              settings: settings,
              launcher: _s.launcher,
              favorites: _s.favorites,
              hidden: _s.offlineSync.hidden,
              useController: !widget.extraCopy,
              lowPower: () => AppServices.saving(settings),
              offline: _s.offlineStore,
              startOnline: _online,
              checkOnline: _s.checkOnline,
              onExit: _stop,
              onLaunched: _quitAfterLaunch,
              onOpenSettings: widget.extraCopy ? null : _openSettings,
              rating: _ratingFor,
              details: _detailsFor,
              recent: _recent,
              launchTimes: widget.extraCopy ? null : _launchTimes,
              onShowGamesChanged: (mode) {
                final s = (_settings ?? settings).copyWith(showGames: mode.name);
                _settings = s;
                if (!widget.extraCopy) _s.settingsStore.save(s);
              },
            )
          : SettingsScreen(
              key: ValueKey(_error),
              initial: settings,
              error: _error,
              onStart: _start,
              onClearCache: _s.clearCaches,
              onSave: (s) async {
                await _s.settingsStore.save(s);
                _settings = s;
              },
              winhancedFound: _s.hasWinhanced,
              storeCounts: () async =>
                  await (_s.esde?.countByStore() ?? _s.winhanced?.countByStore()) ?? const {},
              esdeFound: _s.hasEsde,
              esdeFolder: _s.esde?.paths.esdeDir,
              romFolder: _s.esde?.paths.romRoot,
              onFindEsde: (s) async {
                _settings = s;
                await _s.settingsStore.save(s);
                await _s.findEsde(s);
                setState(() {});
                return _s.hasEsde;
              },
              favorites: _s.favorites,
              offlineSync: _s.offlineSync,
              onOfflineChanged: _offlineChanged,
              onDownloadNow: _downloadNow,
              updates: _s.updates,
              onInstallUpdate: _installUpdate,
              onAppearanceChanged: (s) async {
                // Apply right away so the user sees the new colours.
                setState(() => _settings = s);
                await _s.settingsStore.save(s);
              },
              onScreensChanged: (s) async {
                _settings = s;
                await _s.settingsStore.save(s);
              },
            ),
      builder: (context, child) => NotificationListener<ScrollNotification>(
        onNotification: (_) {
          _scrolled.value++;
          return false;
        },
        child: Stack(
          children: [
            ?child,
            if (catalog == null) FocusRing(scrolled: _scrolled),
          ],
        ),
      ),
    );
  }
}

/// Black screen shown by the screensaver until the trailers start. Any key,
/// controller button or clear mouse movement (after a short grace) quits,
/// and so does waiting too long.
class _ScreensaverWaiting extends StatefulWidget {
  final bool active;
  final void Function(String why) onInput;

  const _ScreensaverWaiting({required this.active, required this.onInput});

  @override
  State<_ScreensaverWaiting> createState() => _ScreensaverWaitingState();
}

class _ScreensaverWaitingState extends State<_ScreensaverWaiting> {
  final _started = DateTime.now();
  StreamSubscription<PlayerCommand>? _pad;
  Timer? _giveUp;
  Offset? _mouse;
  bool _done = false;

  bool get _grace => DateTime.now().difference(_started) < const Duration(milliseconds: 1500);

  void _quit(String why) {
    if (!widget.active || _done) return;
    _done = true;
    widget.onInput(why);
  }

  @override
  void initState() {
    super.initState();
    if (!widget.active) return;
    _pad = ControllerInput.commands().listen((_) {
      if (!_grace) _quit('controller');
    });
    _giveUp = Timer(const Duration(seconds: 45), () => _quit('trailers did not start in 45 s'));
  }

  @override
  void dispose() {
    _pad?.cancel();
    _giveUp?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent && !_grace) _quit('key ${e.logicalKey.keyLabel}');
        return KeyEventResult.handled;
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _quit('click'),
        onPointerHover: (e) {
          if (_grace) {
            _mouse = e.position;
            return;
          }
          final from = _mouse ??= e.position;
          if ((e.position - from).distance > 24) _quit('mouse moved');
        },
        child: const ColoredBox(color: Colors.black, child: SizedBox.expand()),
      ),
    );
  }
}
