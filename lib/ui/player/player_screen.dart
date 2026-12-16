import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/log.dart';
import '../../core/models/trailer.dart';
import '../../core/result.dart';
import '../../services/catalog.dart';
import '../../services/launcher.dart';
import '../../services/settings_store.dart';
import '../../services/shuffle_queue.dart';

/// Fullscreen shuffled trailers. Enter / click launches the game on screen;
/// any other key or moving the mouse exits.
class PlayerScreen extends StatefulWidget {
  final Catalog catalog;
  final Settings settings;
  final Launcher launcher;

  /// Called when the user wants out (key press / mouse move).
  final VoidCallback onExit;

  /// Called after a game was launched successfully.
  final VoidCallback onLaunched;

  const PlayerScreen({
    super.key,
    required this.catalog,
    required this.settings,
    required this.launcher,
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

  PlayableEntry? _current;
  Trailer? _currentTrailer;
  int _generation = 0;
  Timer? _stallTimer;
  Timer? _overlayTimer;
  bool _overlayVisible = false;
  String? _notice;
  Offset? _mouseAnchor;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _video = VideoController(_player);
    _player.setVolume(widget.settings.soundOn ? widget.settings.volume : 0);

    _subs.add(_player.stream.completed.listen((done) {
      if (done) _playNext();
    }));
    _subs.add(_player.stream.error.listen((error) {
      log('Playback error for ${_currentTrailer?.url}: $error');
      _skipCurrent();
    }));
    _subs.add(_player.stream.position.listen((pos) {
      if (pos > Duration.zero) _stallTimer?.cancel();
    }));

    _queue.addAll(widget.catalog.entries);
    _subs.add(widget.catalog.added.listen((entry) {
      _queue.add(entry);
      if (_current == null) _playNext();
    }));
    widget.catalog.addListener(_onCatalogChanged);
    if (!_queue.isEmpty) _playNext();
  }

  void _onCatalogChanged() {
    if (mounted && _current == null) setState(() {});
  }

  void _playNext() {
    if (_leaving || !mounted) return;
    _stallTimer?.cancel();
    final gen = ++_generation;

    PlayableEntry? entry;
    List<Trailer> usable = const [];
    // Skip games whose trailers have all failed this session.
    for (var tries = 0; tries <= _queue.length; tries++) {
      entry = _queue.next();
      if (entry == null) break;
      usable = entry.trailers.where((t) => !_badUrls.contains(t.url)).toList();
      if (usable.isNotEmpty) break;
      _queue.remove(entry);
      entry = null;
    }
    if (entry == null) {
      setState(() {
        _current = null;
        _currentTrailer = null;
      });
      _player.stop();
      return;
    }

    final trailer = (usable..shuffle()).first;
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
    final result = await widget.launcher.launch(entry.game.launch);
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

  bool get _inGrace => DateTime.now().difference(_startedAt) < _inputGrace;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {
      _launch();
    } else {
      _exit();
    }
    return KeyEventResult.handled;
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
              if (e.kind == PointerDeviceKind.mouse) _launch();
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_current != null)
                  Video(controller: _video, controls: NoVideoControls, fill: Colors.black)
                else
                  _Waiting(catalog: widget.catalog),
                if (_current != null)
                  _TitleOverlay(
                    title: _current!.game.title,
                    visible: _overlayVisible,
                  ),
                if (_notice != null) _Notice(text: _notice!),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TitleOverlay extends StatelessWidget {
  final String title;
  final bool visible;
  const _TitleOverlay({required this.title, required this.visible});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 48,
      bottom: 48,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 600),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 28, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              const Text('Press Enter or click to play',
                  style: TextStyle(color: Colors.white70, fontSize: 16)),
            ],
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
          child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 16)),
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
          CatalogStatus.idle || CatalogStatus.loadingLibrary =>
            ('Loading your library…', true),
          CatalogStatus.findingTrailers => (
              'Finding trailers… ${catalog.checkedGames} of ${catalog.totalGames} games checked',
              true
            ),
          CatalogStatus.failed => (catalog.message ?? 'Something went wrong.', false),
          CatalogStatus.done => (
              catalog.message ?? 'None of your games have a trailer we could play.',
              false
            ),
        };
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(48),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy) const CircularProgressIndicator(color: Colors.white54),
                const SizedBox(height: 24),
                Text(text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 20)),
                const SizedBox(height: 12),
                const Text('Press any key to go back',
                    style: TextStyle(color: Colors.white38, fontSize: 14)),
              ],
            ),
          ),
        );
      },
    );
  }
}
