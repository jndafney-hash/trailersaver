import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/log.dart';
import '../../core/models/game.dart';
import '../../core/models/store.dart';
import '../../core/models/trailer.dart';
import '../../core/result.dart';
import '../../platform/controller.dart';
import '../../services/catalog.dart';
import '../../services/favorites_store.dart';
import '../../services/launcher.dart';
import '../../services/player_input.dart';
import '../../services/settings_store.dart';
import '../../services/shuffle_queue.dart';

/// Fullscreen shuffled trailers. Enter / controller A / click launches the
/// game on screen; left/right (arrows, D-pad, bumpers) move between
/// trailers; any other key or button, or moving the mouse, exits.
/// Bindings live in [PlayerInput].
class PlayerScreen extends StatefulWidget {
  final Catalog catalog;
  final Settings settings;
  final Launcher launcher;
  final FavoritesStore favorites;

  /// Called when the user wants out (key press / mouse move).
  final VoidCallback onExit;

  /// Called after a game was launched successfully.
  final VoidCallback onLaunched;

  const PlayerScreen({
    super.key,
    required this.catalog,
    required this.settings,
    required this.launcher,
    required this.favorites,
    required this.onExit,
    required this.onLaunched,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  /// Ignore input this soon after starting (the click/keypress that started
  /// us, and the mouse settling).
  static const _inputGrace = Duration(milliseconds: 1500);

  /// How far the mouse must move to count as "the user is back".
  static const _mouseThreshold = 24.0;

  /// A clip that hasn't started after this long is skipped.
  static const _stallTimeout = Duration(seconds: 20);

  static const _overlayDuration = Duration(seconds: 6);

  late final Player _player;
  late final VideoController _video;
  final _queue = ShuffleQueue<PlayableEntry>();
  final _badUrls = <String>{};
  final _subs = <StreamSubscription<dynamic>>[];
  final _startedAt = DateTime.now();

  /// Trailers shown so far, so "previous" can go back.
  final _history = <(PlayableEntry, Trailer)>[];
  int _historyIndex = -1;
  static const _maxHistory = 50;

  PlayableEntry? _current;
  Trailer? _currentTrailer;
  DateTime _lastCommandAt = DateTime(0);
  PlayerCommand? _lastCommand;
  int _generation = 0;
  Timer? _stallTimer;
  Timer? _overlayTimer;
  bool _overlayVisible = false;
  String? _notice;
  String? _toast;
  Timer? _toastTimer;
  Offset? _mouseAnchor;
  bool _leaving = false;

  /// Set when the "play for N minutes" limit is reached: video stops and
  /// the screen stays black (so the monitor can sleep) until any input.
  bool _timedOut = false;
  Timer? _playLimitTimer;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _video = VideoController(_player);
    _player.setVolume(widget.settings.soundOn ? widget.settings.volume : 0);

    _subs.add(
      _player.stream.completed.listen((done) {
        if (done) _playNext();
      }),
    );
    _subs.add(
      _player.stream.error.listen((error) {
        log('Playback error for ${_currentTrailer?.url}: $error');
        _skipCurrent();
      }),
    );
    _subs.add(
      _player.stream.position.listen((pos) {
        if (pos > Duration.zero) _stallTimer?.cancel();
      }),
    );

    _queue.addAll(widget.catalog.entries);
    _subs.add(
      widget.catalog.added.listen((entry) {
        _queue.add(entry);
        if (_current == null) _playNext();
      }),
    );
    widget.catalog.addListener(_onCatalogChanged);
    _subs.add(ControllerInput.commands().listen(_onCommand));
    final limit = widget.settings.playMinutes;
    if (limit > 0) {
      _playLimitTimer = Timer(Duration(minutes: limit), _onPlayLimit);
    }
    if (!_queue.isEmpty) _playNext();
  }

  void _onCatalogChanged() {
    if (mounted && _current == null) setState(() {});
  }

  void _onPlayLimit() {
    if (!mounted || _leaving) return;
    log('Play time limit reached; going dark');
    _stallTimer?.cancel();
    _overlayTimer?.cancel();
    _generation++;
    _player.stop();
    setState(() {
      _timedOut = true;
      _current = null;
      _currentTrailer = null;
    });
  }

  /// Moves forward: replays history if we went back, else a new pick.
  void _playNext() {
    if (_leaving || !mounted || _timedOut) return;
    while (_historyIndex < _history.length - 1) {
      final (entry, trailer) = _history[++_historyIndex];
      if (!_badUrls.contains(trailer.url)) return _show(entry, trailer);
    }
    final pick = _pickNew();
    if (pick == null) {
      _stallTimer?.cancel();
      _generation++;
      setState(() {
        _current = null;
        _currentTrailer = null;
      });
      _player.stop();
      return;
    }
    _history.add(pick);
    if (_history.length > _maxHistory) _history.removeAt(0);
    _historyIndex = _history.length - 1;
    _show(pick.$1, pick.$2);
  }

  /// Goes back to the trailer before this one (or restarts the first).
  void _playPrevious() {
    if (_leaving || !mounted || _timedOut || _history.isEmpty) return;
    var i = _historyIndex - 1;
    while (i >= 0 && _badUrls.contains(_history[i].$2.url)) {
      i--;
    }
    if (i < 0) i = _historyIndex; // nothing earlier: restart this one
    if (i < 0) return;
    _historyIndex = i;
    final (entry, trailer) = _history[i];
    _show(entry, trailer);
  }

  /// A random game from the shuffle bag and one of its working trailers.
  (PlayableEntry, Trailer)? _pickNew() {
    for (var tries = 0; tries <= _queue.length; tries++) {
      final entry = _queue.next();
      if (entry == null) return null;
      final usable = entry.trailers
          .where((t) => !_badUrls.contains(t.url))
          .toList();
      if (usable.isNotEmpty) return (entry, (usable..shuffle()).first);
      // Every trailer of this game failed this session: drop the game.
      _queue.remove(entry);
    }
    return null;
  }

  void _show(PlayableEntry entry, Trailer trailer) {
    _stallTimer?.cancel();
    final gen = ++_generation;
    setState(() {
      _current = entry;
      _currentTrailer = trailer;
      _overlayVisible = true;
    });
    _overlayTimer?.cancel();
    _overlayTimer = Timer(_overlayDuration, () {
      if (mounted) setState(() => _overlayVisible = false);
    });
    _stallTimer = Timer(_stallTimeout, () {
      if (gen == _generation) {
        log('Trailer stalled, skipping: ${trailer.url}');
        _skipCurrent();
      }
    });
    _player.open(Media(trailer.url));
  }

  void _skipCurrent() {
    final t = _currentTrailer;
    if (t != null) _badUrls.add(t.url);
    _playNext();
  }

  Future<void> _launch() async {
    final entry = _current;
    if (entry == null || _leaving || _inGrace) return;
    _leaving = true;
    await _player.pause();
    var result = await widget.launcher.launch(entry.game.launch);
    final fallback = entry.game.fallbackLaunch;
    if (result is Err && fallback != null) {
      log('Launch failed (${result.failureOrNull}); trying $fallback');
      result = await widget.launcher.launch(fallback);
    }
    if (!mounted) return;
    switch (result) {
      case Ok():
        widget.onLaunched();
      case Err(:final failure):
        _leaving = false;
        setState(() => _notice = failure.message);
        Timer(const Duration(seconds: 5), () {
          if (mounted) setState(() => _notice = null);
        });
        await _player.play();
    }
  }

  void _exit() {
    if (_leaving || _inGrace) return;
    _leaving = true;
    _player.stop();
    widget.onExit();
  }

  Future<void> _toggleFavorite() async {
    final game = _current?.game;
    if (game == null) return;
    final added = await widget.favorites.toggle(game);
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(
      () => _toast = added ? '★  Added to favorites' : 'Removed from favorites',
    );
    _toastTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  bool get _inGrace => DateTime.now().difference(_startedAt) < _inputGrace;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
      final command = PlayerInput.forKey(event.logicalKey);
      if (command != null) _onCommand(command);
    }
    return KeyEventResult.handled;
  }

  void _onCommand(PlayerCommand command) {
    // On Android a controller button can arrive both as a key event and a
    // gamepad event; act on it once.
    final now = DateTime.now();
    if (command == _lastCommand &&
        now.difference(_lastCommandAt) < const Duration(milliseconds: 150)) {
      return;
    }
    _lastCommand = command;
    _lastCommandAt = now;
    if (_timedOut) {
      // Dark screen after the time limit: any input just wakes up and leaves.
      _exit();
      return;
    }
    switch (command) {
      case PlayerCommand.launch:
        _launch();
      case PlayerCommand.next:
        if (_current != null) _playNext();
      case PlayerCommand.previous:
        if (_current != null) _playPrevious();
      case PlayerCommand.favorite:
        _toggleFavorite();
      case PlayerCommand.exit:
        _exit();
    }
  }

  void _onMouseMove(PointerEvent event) {
    if (_inGrace) {
      _mouseAnchor = event.position;
      return;
    }
    final anchor = _mouseAnchor ??= event.position;
    if ((event.position - anchor).distance > _mouseThreshold) _exit();
  }

  @override
  void dispose() {
    widget.catalog.removeListener(_onCatalogChanged);
    for (final s in _subs) {
      s.cancel();
    }
    _stallTimer?.cancel();
    _overlayTimer?.cancel();
    _playLimitTimer?.cancel();
    _toastTimer?.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          cursor: SystemMouseCursors.none,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerHover: _onMouseMove,
            onPointerMove: _onMouseMove,
            onPointerDown: (e) {
              if (e.kind == PointerDeviceKind.mouse) {
                _timedOut ? _exit() : _launch();
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_timedOut)
                  const SizedBox.expand()
                else if (_current != null)
                  Video(
                    controller: _video,
                    controls: NoVideoControls,
                    fill: Colors.black,
                  )
                else
                  _Waiting(catalog: widget.catalog),
                if (_current != null)
                  _TitleOverlay(game: _current!.game, visible: _overlayVisible),
                if (_current != null)
                  _CornerTags(
                    game: _current!.game,
                    favorite: widget.favorites.contains(_current!.game.key),
                  ),
                if (_toast != null) _Toast(text: _toast!),
                if (_notice != null) _Notice(text: _notice!),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Small, always-visible tags in the top-right corner: favorite, PS5,
/// not installed (Discovery Mode).
class _CornerTags extends StatelessWidget {
  final Game game;
  final bool favorite;
  const _CornerTags({required this.game, required this.favorite});

  @override
  Widget build(BuildContext context) {
    final tags = <Widget>[
      if (favorite)
        const _Tag(
          icon: Icons.star_rounded,
          text: 'Favorite',
          color: Colors.amber,
        ),
      if (game.store == Store.playstation)
        const _Tag(
          icon: Icons.sports_esports,
          text: 'PS5 · Remote Play',
          color: Colors.lightBlueAccent,
        )
      else if (game.isNotInstalled)
        const _Tag(
          icon: Icons.download_rounded,
          text: 'Not installed',
          color: Colors.amber,
        ),
    ];
    if (tags.isEmpty) return const SizedBox.shrink();
    return Positioned(
      top: 32,
      right: 32,
      child: IgnorePointer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final t in tags)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: t),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;
  const _Tag({required this.icon, required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: 0.8,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.8)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(width: 6),
            Text(
              text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Toast extends StatelessWidget {
  final String text;
  const _Toast({required this.text});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 32,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Text(
              text,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
          ),
        ),
      ),
    );
  }
}

/// Game name, where it's from, and what Enter/Ⓐ will do. Fades after a
/// few seconds, comes back when the trailer changes.
class _TitleOverlay extends StatelessWidget {
  final Game game;
  final bool visible;
  const _TitleOverlay({required this.game, required this.visible});

  String get _hint => switch (game.action) {
    LaunchAction.play => 'Enter / Ⓐ to play',
    LaunchAction.install => 'Enter / Ⓐ to install',
    LaunchAction.openInWinhanced => 'Enter / Ⓐ to open in Winhanced',
  };

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Positioned(
      left: 48,
      bottom: 48,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 600),
        child: ClipRRect(
          // Clip instead of borderRadius: rounded corners can't be combined
          // with a one-sided border.
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.6),
              border: Border(left: BorderSide(color: accent, width: 4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  game.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.25),
                    border: Border.all(color: accent),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    game.systemLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '$_hint  ·  ◀ ▶ browse  ·  Ⓨ / F favorite',
                  style: const TextStyle(color: Colors.white70, fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  final String text;
  const _Notice({required this.text});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 40,
      left: 0,
      right: 0,
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(14),
          color: Colors.red.shade900.withValues(alpha: 0.85),
          child: Text(
            text,
            style: const TextStyle(color: Colors.white, fontSize: 16),
          ),
        ),
      ),
    );
  }
}

/// Shown until the first trailer is ready (or if none can be found).
class _Waiting extends StatelessWidget {
  final Catalog catalog;
  const _Waiting({required this.catalog});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: catalog,
      builder: (context, _) {
        final (text, busy) = switch (catalog.status) {
          CatalogStatus.idle ||
          CatalogStatus.loadingLibrary => ('Loading your library…', true),
          CatalogStatus.findingTrailers => (
            'Finding trailers… ${catalog.checkedGames} of ${catalog.totalGames} games checked',
            true,
          ),
          CatalogStatus.failed => (
            catalog.message ?? 'Something went wrong.',
            false,
          ),
          CatalogStatus.done => (
            catalog.message ??
                'None of your games have a trailer we could play.',
            false,
          ),
        };
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(48),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy)
                  const CircularProgressIndicator(color: Colors.white54),
                const SizedBox(height: 24),
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 20),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Press any key or button to go back',
                  style: TextStyle(color: Colors.white38, fontSize: 14),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
