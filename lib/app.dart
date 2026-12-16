import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'core/cache/json_cache.dart';
import 'core/net/http_fetcher.dart';
import 'core/net/rate_limiter.dart';
import 'core/library_source.dart';
import 'platform/steam_paths.dart';
import 'platform/winhanced_paths.dart';
import 'platform/window.dart';
import 'services/catalog.dart';
import 'services/fallback_library_source.dart';
import 'services/favorites_store.dart';
import 'services/launcher.dart';
import 'services/settings_store.dart';
import 'sources/steam/steam_library_source.dart';
import 'sources/steam/steam_local_library.dart';
import 'sources/winhanced/winhanced_db.dart';
import 'sources/winhanced/winhanced_library_source.dart';
import 'trailers/steam_store/steam_search_trailer_provider.dart';
import 'trailers/steam_store/steam_store_trailer_provider.dart';
import 'ui/app_theme.dart';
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

  AppServices._(
      this.fetcher,
      this.settingsStore,
      this.favorites,
      this.launcher,
      this.steamLibraryCache,
      this.steamTrailerCache,
      this.steamMatchCache,
      this.steamStoreLimiter,
      this.winhancedDbPath);

  static Future<AppServices> create(Directory cacheDir) async {
    final favorites = FavoritesStore();
    await favorites.load();
    return AppServices._(
      HttpFetcher(http.Client()),
      SettingsStore(),
      favorites,
      Launcher(),
      await JsonCache.open(cacheDir, 'steam_library'),
      await JsonCache.open(cacheDir, 'steam_trailers'),
      await JsonCache.open(cacheDir, 'steam_title_matches'),
      RateLimiter(const Duration(milliseconds: 1600)),
      winhancedLibraryPath(),
    );
  }

  bool get hasWinhanced {
    final p = winhancedDbPath;
    return p != null && WinhancedDb.exists(p);
  }

  WinhancedLibrarySource? get winhanced =>
      hasWinhanced ? WinhancedLibrarySource(dbPath: winhancedDbPath!) : null;

  /// Something to load games from: Winhanced, or a Steam account.
  bool canStart(Settings s) => hasWinhanced || s.hasSteamAccount;

  /// Library sources in order of preference: Winhanced (every store), then
  /// the Steam Web API if Winhanced can't be read. New sources go here
  /// (see CLAUDE.md).
  LibrarySource librarySource(Settings settings) => FallbackLibrarySource([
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
      discoveryMode: settings.discoveryMode,
      disabledStores: settings.disabledStores,
      onlyKeys: settings.favoritesOnly ? favorites.keys : null,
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

  const TrailerSaverApp({super.key, required this.services, required this.screensaverMode});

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
    _s.settingsStore.load().then((settings) {
      setState(() => _settings = settings);
      if (widget.screensaverMode && _s.canStart(settings)) _start(settings);
    });
  }

  Future<void> _start(Settings settings) async {
    await _s.settingsStore.save(settings);
    final catalog = _s.buildCatalog(settings)..addListener(_onCatalogChanged);
    setState(() {
      _settings = settings;
      _error = null;
      _catalog = catalog;
    });
    await AppWindow.setFullScreen(true);
    catalog.load();
  }

  /// If nothing at all could be loaded, go back to settings and say why.
  void _onCatalogChanged() {
    final c = _catalog;
    if (c == null || widget.screensaverMode) return;
    if (c.status == CatalogStatus.failed) _stop(error: c.message);
  }

  Future<void> _stop({String? error}) async {
    final c = _catalog;
    c?.removeListener(_onCatalogChanged);
    setState(() {
      _catalog = null;
      _error = error;
    });
    c?.dispose();
    await _s.flush();
    if (widget.screensaverMode) {
      await AppWindow.quit();
    } else {
      await AppWindow.setFullScreen(false);
    }
  }

  Future<void> _quitAfterLaunch() async {
    _catalog?.dispose();
    await _s.flush();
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
      home: settings == null
          ? const Scaffold(backgroundColor: Colors.black)
          : catalog != null
              ? PlayerScreen(
                  key: ObjectKey(catalog),
                  catalog: catalog,
                  settings: settings,
                  launcher: _s.launcher,
                  favorites: _s.favorites,
                  onExit: _stop,
                  onLaunched: _quitAfterLaunch,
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
                  storeCounts: () async => await _s.winhanced?.countByStore() ?? const {},
                  favorites: _s.favorites,
                  onAppearanceChanged: (s) async {
                    // Apply right away so the user sees the new colours.
                    setState(() => _settings = s);
                    await _s.settingsStore.save(s);
                  },
                ),
    );
  }
}
