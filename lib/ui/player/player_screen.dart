import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../platform_colors.dart';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/log.dart';
import '../../core/models/game.dart';
import '../../core/models/install_state.dart';
import '../../core/models/store.dart';
import '../../core/models/trailer.dart';
import '../../core/result.dart';
import '../../platform/controller.dart';
import '../../platform/window.dart';
import '../../platform/idle_watcher.dart';
import '../../services/app_log.dart';
import '../../services/catalog.dart';
import '../../services/favorites_store.dart';
import '../../services/launcher.dart';
import '../../services/offline_store.dart';
import '../../services/player_input.dart';
import '../../services/settings_store.dart';
import '../../services/recent_store.dart';
import '../../services/launch_times.dart';
import '../../services/shuffle_queue.dart';
import '../../trailers/steam_store/steam_reviews.dart';

/// Fullscreen shuffled trailers. Enter / controller A / click launches the
/// game on screen; left/right (arrows, D-pad, bumpers) move between
/// trailers; any other key or button, or moving the mouse, exits.
/// Bindings live in [PlayerInput].
bool _never() => false;

class PlayerScreen extends StatefulWidget {
  final Catalog catalog;
  final Settings settings;
  final Launcher launcher;
  final FavoritesStore favorites;

  /// Games marked "Don't play": skipped.
  final FavoritesStore? hidden;

  /// Listen to game controllers. Off for extra-monitor copies, so one
  /// button press doesn't act on every screen at once.
  final bool useController;

  /// Battery saver in effect right now (checked for each trailer).
  final bool Function() lowPower;

  /// Trailers saved on this PC: played instead of streaming when there.
  final OfflineStore offline;

  /// Whether the internet was reachable at start. Offline, only saved
  /// trailers play.
  final bool startOnline;
  final Future<bool> Function() checkOnline;

  /// Called when the user wants out (key press / mouse move).
  final VoidCallback onExit;

  /// Called after a game was launched successfully.
  final VoidCallback onLaunched;

  /// View + Menu pressed together: open TrailerSaver's settings.
  final VoidCallback? onOpenSettings;

  /// Which games play was switched during trailers (to remember it).
  final void Function(ShowGames)? onShowGamesChanged;

  /// Steam review summary for the info card (null: unknown / not on Steam).
  final Future<SteamRating?> Function(Game)? rating;

  /// Games played recently, kept between runs (picked last).
  final RecentStore? recent;

  /// How long games took to start before (launch screen's bar).
  final LaunchTimes? launchTimes;

  /// Genres and release year for the info card.
  final Future<SteamDetails?> Function(Game)? details;

  const PlayerScreen({
    super.key,
    required this.catalog,
    required this.settings,
    required this.launcher,
    required this.favorites,
    this.hidden,
    this.useController = true,
    this.lowPower = _never,
    required this.offline,
    required this.startOnline,
    required this.checkOnline,
    required this.onExit,
    required this.onLaunched,
    this.onOpenSettings,
    this.onShowGamesChanged,
    this.rating,
    this.details,
    this.recent,
    this.launchTimes,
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

  /// A streamed trailer that hasn't started by then is skipped (a saved
  /// one plays next); it gets saved in the background for next time.
  static const _streamStallTimeout = Duration(seconds: 15);

  /// After the player reports an error, how long to wait for the picture
  /// before skipping. Many of its "errors" are harmless (e.g. hardware
  /// decoding unavailable, so it decodes in software and plays on).
  static const _errorGrace = Duration(seconds: 4);
  Timer? _errorTimer;
  DateTime? _shownAt;
  bool _started = false;
  int _logLines = 0; // player messages logged for this trailer
  Timer? _pendingExit;
  DateTime _lastAction = DateTime(2000);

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

  /// What is actually playing: a saved file's path or a stream URL.
  String? _currentSource;
  late bool _online = widget.startOnline;
  Timer? _onlineTimer;
  DateTime _lastCommandAt = DateTime(0);
  PlayerCommand? _lastCommand;
  int _generation = 0;
  Timer? _stallTimer;
  Timer? _overlayTimer;

  // Touch: a tap shows big on-screen buttons (hidden again after a while
  // or by another tap); a sideways swipe goes to the next/previous trailer.
  bool _touchButtons = false;
  Timer? _touchButtonsTimer;
  final _touchStarts = <int, (Offset, DateTime)>{};
  int? _pointerOnButtons;
  bool _overlayVisible = false;
  String? _notice;
  String? _toast;
  Timer? _toastTimer;
  Offset? _mouseAnchor;
  bool _leaving = false;

  /// Shown while a launch is under way ("Starting Figment…").
  String? _launching;
  DateTime? _launchedAt;

  /// The trailer's last picture, shown blurred behind the launch screen.
  Uint8List? _launchStill;

  /// How long this launch is expected to take (fills the bar).
  Duration _launchExpected = const Duration(seconds: 20);
  static const _launchFade = Duration(milliseconds: 500);
  Timer? _launchSlowTimer;

  /// Steam rating of the game on screen, for the info card.
  SteamRating? _rating;
  SteamDetails? _details;

  /// Which games play (D-pad up/down switches).
  late ShowGames _showGames = ShowGames.byName(widget.settings.showGames);

  /// Black over the picture: fades in as a trailer starts, out at its end
  /// and when switching, so trailers don't cut hard into each other.
  bool _dark = true;
  static const _fadeIn = Duration(milliseconds: 500);
  static const _fadeOut = Duration(milliseconds: 300);
  static const _endFade = Duration(milliseconds: 700);
  double get _volume => widget.settings.soundOn ? widget.settings.volume : 0;

  /// Set when the "play for N minutes" limit is reached: video stops and
  /// the screen stays black (so the monitor can sleep) until any input.
  bool _timedOut = false;
  Timer? _playLimitTimer;

  @override
  void initState() {
    super.initState();
    // Warnings too, so the playback log says why a video won't play.
    _player = Player(configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
    _subs.add(
      _player.stream.log.listen((l) {
        if (_logLines++ < 6) AppLog.note('  mpv ${l.level} ${l.prefix}: ${l.text.trim()}');
        // The last real complaint, for the "didn't play" list (the ones
        // every trailer prints are left out).
        final text = l.text.trim();
        if (!_harmless.any(text.contains)) _lastMessage = '${l.prefix}: $text';
      }),
    );
    final saving = widget.lowPower();
    // Battery saver: draw into a 720p picture instead of full size (less
    // GPU work every frame; trailers still fill the screen).
    _video = VideoController(
      _player,
      configuration: saving
          ? const VideoControllerConfiguration(width: 1280, height: 720)
          : const VideoControllerConfiguration(),
    );
    _player.setVolume(widget.settings.soundOn ? widget.settings.volume : 0);
    // Muted: don't decode audio at all.
    if (!widget.settings.soundOn) _mpv('aid', 'no');

    _subs.add(
      _player.stream.completed.listen((done) {
        if (done) _playNext();
      }),
    );
    _subs.add(
      _player.stream.error.listen((error) {
        AppLog.note('  Player reported: $error');
        _lastMessage = error;
        if (_errorTimer?.isActive ?? false) return;
        final gen = _generation;
        _errorTimer = Timer(_errorGrace, () {
          if (gen != _generation || !mounted || _leaving) return;
          if (_started && _player.state.playing) return; // harmless: it plays
          AppLog.note('  Skipped: it did not start after that error');
          _skipReason = 'error, then no picture';
          if (_online && _currentSource == _currentTrailer?.url) _recheckOnline();
          _skipCurrent();
        });
      }),
    );
    _subs.add(
      _player.stream.width.listen((w) {
        final h = _player.state.height;
        if (w != null && w > 0) AppLog.note('  Picture size ${w}x${h ?? '?'}');
      }),
    );
    _subs.add(
      _player.stream.position.listen((pos) {
        if (pos > Duration.zero) {
          _stallTimer?.cancel();
          final dur = _player.state.duration;
          if (_started && !_dark && dur > const Duration(seconds: 3) && dur - pos < _endFade) {
            _goDark(_endFade); // the trailer is ending: ease out
          }
          if (!_started) {
            _started = true;
            _goLight();
            final at = _shownAt;
            AppLog.note(
              '  Playing'
              '${at == null ? '' : ' (started in ${DateTime.now().difference(at).inMilliseconds / 1000} s)'}',
            );
          }
        }
      }),
    );

    _queue.addAll(widget.catalog.entries);
    _subs.add(
      widget.catalog.added.listen((entry) {
        _queue.add(entry);
        if (_current == null && _readyToShuffle) _playNext();
      }),
    );
    // The library arrives in the same order every time; picking the very
    // first game found would start with the same trailers each run. Wait a
    // moment (or until plenty have arrived) so the shuffle has a real choice.
    _warmUp = Timer(const Duration(milliseconds: 2500), () {
      _warm = true;
      if (_current == null && mounted) _playNext();
    });
    widget.catalog.addListener(_onCatalogChanged);
    if (widget.useController) {
      _subs.add(ControllerInput.commands().listen((c) => _onCommand(c, from: 'controller')));
    }
    final limit = widget.settings.playMinutes;
    if (limit > 0) {
      _playLimitTimer = Timer(Duration(minutes: limit), _onPlayLimit);
    }
    if (!_online) _watchForInternet();
    if (_readyToShuffle) _playNext();
  }

  Timer? _warmUp;
  bool _warm = false;
  bool get _readyToShuffle => !_queue.isEmpty && (_warm || _queue.length >= 400);

  /// A stream failed: maybe the internet went away.
  Future<void> _recheckOnline() async {
    if (await widget.checkOnline() || !mounted || !_online) return;
    log('Internet gone; playing saved trailers only');
    setState(() => _online = false);
    _watchForInternet();
  }

  /// While offline, check now and then whether the internet is back.
  void _watchForInternet() {
    _onlineTimer?.cancel();
    _onlineTimer = Timer.periodic(const Duration(minutes: 2), (_) async {
      if (await widget.checkOnline() && mounted) {
        _onlineTimer?.cancel();
        setState(() => _online = true);
        if (_current == null) _playNext();
      }
    });
  }

  /// Sets an mpv option; ignored where unsupported.
  void _mpv(String name, String value) {
    final native = _player.platform;
    if (native is NativePlayer) {
      native.setProperty(name, value).catchError((Object e) => log('mpv $name: $e'));
    }
  }

  bool _isSaved(PlayableEntry e) {
    final path = _savedPath(e);
    return path != null && !_badUrls.contains(path);
  }

  /// A trailer already on the device: saved for offline, or a local video
  /// (ES-DE's downloaded media).
  String? _savedPath(PlayableEntry e) =>
      widget.offline.pathFor(e.game.key) ??
      e.trailers.where((t) => t.isLocal).map((t) => t.url).firstOrNull;

  /// Offline, only games with a saved trailer can play.
  bool _canPlay(PlayableEntry e) =>
      !(widget.hidden?.contains(e.game.key) ?? false) &&
      _shows(_showGames, e) &&
      (_online || _isSaved(e));

  /// Installed state not known (e.g. emulators) counts as installed.
  static bool _shows(ShowGames mode, PlayableEntry e) => switch (mode) {
    ShowGames.all => true,
    ShowGames.installed => !e.game.isNotInstalled,
    ShowGames.notInstalled => e.game.isNotInstalled,
  };

  void _switchShowGames(int step) {
    if (_leaving || _timedOut) return;
    const modes = ShowGames.values;
    final next = modes[(modes.indexOf(_showGames) + step) % modes.length];
    final any = _queue.any(
      (e) =>
          _shows(next, e) &&
          !(widget.hidden?.contains(e.game.key) ?? false) &&
          (_online || _isSaved(e)),
    );
    if (!any) {
      _showToast('No trailers for “${next.label}” yet');
      return;
    }
    AppLog.note('Showing: ${next.label}');
    _showGames = next;
    widget.onShowGamesChanged?.call(next);
    _showToast('${next.label}  ·  ${next.hint}', seconds: 3);
    final current = _current;
    if (current == null || !_shows(next, current)) _playNext();
  }

  void _showToast(String text, {int seconds = 2}) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(Duration(seconds: seconds), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  /// Fades the picture (and sound) out.
  void _goDark(Duration time) {
    if (_dark || !mounted) return;
    setState(() => _dark = true);
    _rampVolume(0, time);
  }

  /// Fades the new trailer's picture (and sound) in.
  void _goLight() {
    if (!mounted) return;
    setState(() => _dark = false);
    _rampVolume(_volume, _fadeIn);
  }

  int _rampId = 0;
  Future<void> _rampVolume(double to, Duration time) async {
    if (!widget.settings.soundOn) return;
    final id = ++_rampId;
    final from = _player.state.volume;
    const steps = 8;
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(time ~/ steps);
      if (id != _rampId || !mounted) return;
      await _player.setVolume(from + (to - from) * i / steps);
    }
  }

  void _onCatalogChanged() {
    if (mounted && _current == null) setState(() {});
  }

  void _onPlayLimit() {
    if (!mounted || _leaving) return;
    log('Play time limit reached; going dark');
    AppWindow.keepAwake(false); // let the screen sleep as usual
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
      if (!_canPlay(entry)) continue;
      if (_isSaved(entry) || !_badUrls.contains(trailer.url)) return _show(entry, trailer);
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
    bool playable((PlayableEntry, Trailer) h) =>
        _canPlay(h.$1) && (_isSaved(h.$1) || !_badUrls.contains(h.$2.url));
    while (i >= 0 && !playable(_history[i])) {
      i--;
    }
    if (i < 0) i = _historyIndex; // nothing earlier: restart this one
    if (i < 0) return;
    _historyIndex = i;
    final (entry, trailer) = _history[i];
    _show(entry, trailer);
  }

  /// A random game from the shuffle bag and one of its working trailers.
  /// Games played recently (this run or the last ones) wait their turn
  /// while there are others, so every start doesn't open with the same few.
  (PlayableEntry, Trailer)? _pickNew() {
    final recent = widget.recent?.last(_queue.length ~/ 2) ?? const <String>{};
    bool fresh(PlayableEntry e) => !recent.contains(e.game.key);
    bool any(PlayableEntry e) => true;
    for (final extra in [fresh, any]) {
      // Saved trailers first: they start instantly.
      final saved = _queue.nextWhereAnyRound((e) => extra(e) && _isSaved(e) && _canPlay(e));
      if (saved != null) return (saved, saved.trailers.first);
      final streamed = _queue.nextWhereAnyRound(
        (e) => extra(e) && _canPlay(e) && e.trailers.any((t) => !_badUrls.contains(t.url)),
      );
      if (streamed != null) {
        final usable = streamed.trailers.where((t) => !_badUrls.contains(t.url)).toList();
        return (streamed, (usable..shuffle()).first);
      }
    }
    return null;
  }

  bool _skippedIntro = false;
  bool _retriedFromStart = false;

  void _show(PlayableEntry entry, Trailer trailer, {bool fromStart = false}) {
    if (!fromStart) _retriedFromStart = false;
    _stallTimer?.cancel();
    final gen = ++_generation;
    widget.recent?.played(entry.game.key);
    setState(() {
      _current = entry;
      _currentTrailer = trailer;
      _overlayVisible = true;
      _rating = null;
      _details = null;
    });
    final details = widget.details;
    if (details != null) {
      details(entry.game)
          .then((d) {
            if (gen == _generation && mounted && d != null) setState(() => _details = d);
          })
          .catchError((Object _) {});
    }
    final rating = widget.rating;
    if (rating != null) {
      rating(entry.game)
          .then((r) {
            if (gen == _generation && mounted && r != null) setState(() => _rating = r);
          })
          .catchError((Object _) {});
    }
    _overlayTimer?.cancel();
    _overlayTimer = Timer(_overlayDuration, () {
      if (mounted) setState(() => _overlayVisible = false);
    });
    _stallTimer = Timer(_isSaved(entry) ? _stallTimeout : _streamStallTimeout, () {
      if (gen == _generation) {
        AppLog.note('  Skipped: no picture after ${_isSaved(entry) ? 20 : 15} s');
        _skipReason = 'no picture after ${_isSaved(entry) ? 20 : 15} s';
        _skipCurrent();
      }
    });
    final saving = widget.lowPower();
    // Battery saver: the smaller file, or a lower-quality stream (~540p).
    _mpv('hls-bitrate', saving ? '2000000' : 'max');
    _started = false;
    _logLines = 0;
    _lastMessage = null;
    _skipReason = 'did not play';
    _shownAt = DateTime.now();
    _errorTimer?.cancel();
    // A trailer on screen fades out first; then the next one opens.
    final wasShowing = !_dark;
    _goDark(_fadeOut);
    if (!wasShowing) {
      _open(entry, trailer, gen, saving, fromStart);
    } else {
      Timer(_fadeOut, () {
        if (gen == _generation && mounted) _open(entry, trailer, gen, saving, fromStart);
      });
    }
  }

  Future<void> _open(
    PlayableEntry entry,
    Trailer trailer,
    int gen,
    bool saving, [
    bool fromStart = false,
  ]) async {
    final key = entry.game.key;
    if (_isSaved(entry) && (widget.offline.pathFor(key)?.endsWith('.m3u8') ?? false)) {
      // Older saves are many pieces: join them into one file first.
      final ok = await widget.offline.makePlayable(key);
      AppLog.note(
        '  Joined saved pieces for ${entry.game.title}: '
        '${ok ? 'done' : 'failed, streaming it instead (saved again later)'}',
      );
      if (gen != _generation || !mounted) return;
    }
    final saved = _isSaved(entry);
    final source = saved ? _savedPath(entry)! : (saving ? trailer.sdFile : null) ?? trailer.url;
    _currentSource = source;
    if (!Trailer.safeToPlay(source)) {
      AppLog.note('  Refused to play an unsafe address for ${entry.game.title}');
      _badUrls.add(source);
      _playNext();
      return;
    }
    // Saved HLS trailers keep their sound in a separate file.
    final audio = saved && widget.settings.soundOn ? widget.offline.audioPathFor(key) : null;
    // Clear (or set) the separate sound file for this trailer. Setting the
    // option to '' would mean "one sound file named ''", an error.
    final native = _player.platform;
    if (native is NativePlayer) {
      await native
          .command(['change-list', 'audio-files', audio == null ? 'clr' : 'set', audio ?? ''])
          .catchError((Object e) => log('audio-files: $e'));
    }
    // Skip slow openings (logos, black) and start quiet: the sound fades
    // in with the picture.
    final skip = fromStart ? 0 : widget.settings.skipIntroSeconds;
    _skippedIntro = skip > 0;
    if (native is NativePlayer) {
      await native
          .setProperty('start', skip > 0 ? '$skip' : 'none')
          .catchError((Object e) => log('start: $e'));
    }
    if (widget.settings.soundOn) {
      _rampId++;
      await _player.setVolume(0);
    }
    if (gen != _generation || !mounted) return;
    AppLog.note(
      '${entry.game.title} [${entry.game.systemLabel}]: '
      '${saved ? 'saved file ${source.split(RegExp(r'[\\/]')).last}' : 'streaming'}',
    );
    await _player.open(Media(source));
  }

  // Messages mpv prints for every trailer, which say nothing about a failure.
  static const _harmless = [
    'Reading plaintext playlist',
    'Failed to create file cache',
    'Failed to create EGL surface',
    '_setProperty(osc',
  ];
  String? _lastMessage;
  String _skipReason = 'did not play';

  /// One line for the "didn't play" list: which game, what kind of file,
  /// why, and the player's last complaint.
  void _noteProblem() {
    final entry = _current;
    final trailer = _currentTrailer;
    if (entry == null || trailer == null) return;
    final source = _currentSource ?? trailer.url;
    final saved = _isSaved(entry);
    String kind() {
      if (saved) return 'saved file ${source.split(RegExp(r'[\\/]')).last}';
      final path = Uri.tryParse(source)?.path.toLowerCase() ?? '';
      final type = path.endsWith('.m3u8')
          ? 'HLS'
          : path.endsWith('.mpd')
          ? 'DASH'
          : path.endsWith('.webm')
          ? 'WebM'
          : path.endsWith('.mp4')
          ? 'MP4'
          : 'other';
      return 'streamed $type';
    }

    AppLog.problem(
      '${entry.game.title} [${entry.game.systemLabel}] · ${kind()} · $_skipReason'
      '${_skippedIntro || _retriedFromStart ? ' · tried from the start too' : ''}'
      '${_online ? '' : ' · offline'}'
      '${_lastMessage == null ? '' : ' · last message: $_lastMessage'}',
    );
  }

  void _skipCurrent() {
    // Started part-way in (skip openings) and it didn't play: some files
    // can't start mid-way. Try once more from the beginning first.
    final entry = _current, trailer = _currentTrailer;
    if (_skippedIntro && !_retriedFromStart && entry != null && trailer != null) {
      _retriedFromStart = true;
      AppLog.note('  Trying again from the beginning');
      _show(entry, trailer, fromStart: true);
      return;
    }
    _noteProblem();
    final source = _currentSource;
    if (source != null) _badUrls.add(source);
    _playNext();
  }

  Future<void> _launch() async {
    final entry = _current;
    if (entry == null || _leaving || _inGrace) {
      if (_launching == null) {
        _showToast(
          entry == null
              ? 'No game on screen yet'
              : _inGrace
              ? 'Just starting up. Press Ⓐ again in a moment'
              : 'One moment…',
        );
      }
      AppLog.note(
        'Play pressed but ignored (${entry == null
            ? 'no game on screen'
            : _leaving
            ? 'already leaving'
            : 'first 1.5 s'})',
      );
      return;
    }
    _leaving = true;
    final game = entry.game;
    setState(() {
      _launching = switch (game.action) {
        LaunchAction.play => 'Starting the game…',
        LaunchAction.install => 'Opening the install page…',
        LaunchAction.openInWinhanced => 'Opening Winhanced…',
      };
      _launchedAt = DateTime.now();
      _launchExpected =
          widget.launchTimes?.expected(
            game.key,
            fallback: Duration(seconds: game.action == LaunchAction.play ? 20 : 6),
          ) ??
          const Duration(seconds: 20);
    });
    unawaited(_fadeToLaunchScreen());
    _launchSlowTimer = Timer(const Duration(seconds: 10), () {
      if (mounted && _launching != null) {
        setState(() => _launching = '${_launching!}  Still starting · Ⓑ closes TrailerSaver');
      }
    });
    AppLog.note('Launching ${entry.game.title}: ${entry.game.launch}');
    AppWindow.noteWindowsBeforeLaunch();
    var result = await widget.launcher.launch(entry.game.launch);
    AppLog.note('  Launch ${result is Ok ? 'sent' : 'failed: ${result.failureOrNull}'}');
    final fallback = entry.game.fallbackLaunch;
    if (result is Err && fallback != null) {
      log('Launch failed (${result.failureOrNull}); trying $fallback');
      result = await widget.launcher.launch(fallback);
      AppLog.note(
        '  Fallback $fallback: ${result is Ok ? 'sent' : 'failed: ${result.failureOrNull}'}',
      );
    }
    if (!mounted) return;
    switch (result) {
      case Ok():
        // The launch screen stays until the launched window (game,
        // install page) appears; then that window takes over. Games can
        // take a while to open their window (Steam starting, shaders...);
        // store pages are quicker.
        final took = await AppWindow.handOverAfterLaunch(
          beforeHide: _player.pause,
          wait: Duration(seconds: game.action == LaunchAction.play ? 120 : 30),
          visibleWait: Duration(seconds: game.action == LaunchAction.play ? 12 : 20),
        );
        if (took != null) widget.launchTimes?.note(game.key, took);
        widget.onLaunched();
      case Err(:final failure):
        _leaving = false;
        _launchSlowTimer?.cancel();
        setState(() {
          _launching = null;
          _launchStill = null;
          _notice = failure.message;
        });
        Timer(const Duration(seconds: 5), () {
          if (mounted) setState(() => _notice = null);
        });
        await _player.play();
        _goLight();
    }
  }

  /// Ⓐ pressed: keep the trailer's last picture for the background, fade
  /// the trailer (and its sound) out under the launch screen, then pause
  /// it so the game gets the computer to itself.
  Future<void> _fadeToLaunchScreen() async {
    try {
      final still = await _player.screenshot().timeout(
        const Duration(milliseconds: 400),
        onTimeout: () => null,
      );
      if (mounted && _launching != null && still != null) setState(() => _launchStill = still);
    } catch (_) {}
    if (!mounted || _launching == null) return;
    _goDark(_launchFade);
    await Future<void>.delayed(_launchFade);
    if (mounted && _launching != null) await _player.pause();
  }

  void _exit(String why) {
    if (_leaving || _inGrace) return;
    _leaving = true;
    IdleWatcher.note('Trailers closed: $why');
    AppLog.note('Closed: $why');
    _player.stop();
    widget.onExit();
  }

  void _openSettings(String from) {
    final open = widget.onOpenSettings;
    if (open == null || _leaving) return;
    _leaving = true;
    _pendingExit?.cancel();
    AppLog.note('Settings opened ($from)');
    _player.stop();
    open();
  }

  Future<void> _toggleFavorite() async {
    final game = _current?.game;
    if (game == null) return;
    final added = await widget.favorites.toggle(game);
    if (!mounted) return;
    _showToast(added ? '★  Added to favorites' : 'Removed from favorites');
  }

  bool get _inGrace => DateTime.now().difference(_startedAt) < _inputGrace;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
      final key = event.logicalKey;
      final combo = PlayerInput.settingsComboKeys;
      if (combo.contains(key) &&
          combo.every(
            (k) => k == key || HardwareKeyboard.instance.logicalKeysPressed.contains(k),
          )) {
        _onCommand(PlayerCommand.settings, from: 'Select + Start');
        return KeyEventResult.handled;
      }
      final command = PlayerInput.forKey(key);
      if (command != null) {
        _onCommand(
          command,
          from: 'key ${key.keyLabel}',
          // Select/Start alone wait a little longer for the other half.
          exitDelay: combo.contains(key) ? 600 : 300,
        );
      }
    }
    return KeyEventResult.handled;
  }

  void _onCommand(PlayerCommand command, {required String from, int exitDelay = 300}) {
    // A controller button can arrive both as a key (Steam Input, Xbox mode,
    // Android) and as a controller event; act on it once.
    final now = DateTime.now();
    if (command == _lastCommand &&
        now.difference(_lastCommandAt) < const Duration(milliseconds: 350)) {
      return;
    }
    _lastCommand = command;
    _lastCommandAt = now;
    // One press can arrive twice from different sources (a controller seen
    // twice in Xbox mode/Winhanced, or as a key and a button) meaning two
    // things, e.g. "next" and "stop". Any real command next to a stop wins.
    if (command == PlayerCommand.exit && _launching != null) {
      // Waiting for the game's window: a stop button closes TrailerSaver
      // now (not the echo of the Ⓐ press itself).
      final since = now.difference(_launchedAt ?? now);
      if (since > const Duration(milliseconds: 1500)) {
        AppLog.note('Stop pressed while the game starts ($from)');
        AppWindow.stopWaiting();
      }
      return;
    }
    if (command == PlayerCommand.exit && !_timedOut) {
      if (now.difference(_lastAction) < const Duration(milliseconds: 400)) {
        AppLog.note('Ignored stop ($from) right after another button');
        return;
      }
      _pendingExit?.cancel();
      // Controller presses were already held back a moment in
      // ControllerInput; keys wait here.
      final wait = from == 'controller' ? 100 : exitDelay;
      _pendingExit = Timer(Duration(milliseconds: wait), () => _exit(from));
      return;
    }
    if (command != PlayerCommand.exit) {
      _lastAction = now;
      if (_pendingExit?.isActive ?? false) {
        AppLog.note('${command.name} wins over a stop pressed at the same time');
        _pendingExit?.cancel();
      }
    }
    if (_timedOut) {
      // Dark screen after the time limit: any input just wakes up and leaves.
      _exit('$from after the play time limit');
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
      case PlayerCommand.modeNext:
        _switchShowGames(1);
      case PlayerCommand.modePrevious:
        _switchShowGames(-1);
      case PlayerCommand.settings:
        _openSettings(from);
      case PlayerCommand.exit:
        _exit(from);
    }
  }

  void _onPointerDown(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse) {
      _timedOut ? _exit('click after the play time limit') : _launch();
      return;
    }
    _touchStarts[e.pointer] = (e.position, DateTime.now());
  }

  void _onPointerUp(PointerUpEvent e) {
    final start = _touchStarts.remove(e.pointer);
    final onButtons = _pointerOnButtons == e.pointer;
    if (onButtons) _pointerOnButtons = null;
    if (start == null || onButtons) return;
    final (from, at) = start;
    final move = e.position - from;
    if (_timedOut) {
      _exit('touch after the play time limit');
      return;
    }
    if (_launching != null || _inGrace) return;
    if (move.dx.abs() > 80 && move.dx.abs() > move.dy.abs() * 1.5) {
      _onCommand(move.dx < 0 ? PlayerCommand.next : PlayerCommand.previous, from: 'swipe');
      return;
    }
    final quick = DateTime.now().difference(at) < const Duration(milliseconds: 600);
    if (move.distance < _mouseThreshold && quick) _showTouchButtons(!_touchButtons);
  }

  void _showTouchButtons(bool show) {
    _touchButtonsTimer?.cancel();
    if (show) {
      _touchButtonsTimer = Timer(const Duration(seconds: 6), () => _showTouchButtons(false));
    }
    if (mounted && show != _touchButtons) setState(() => _touchButtons = show);
  }

  /// A press on one of the on-screen buttons.
  void _onTouchButton(PlayerCommand command) {
    if (command == PlayerCommand.exit) {
      _exit('touch Close');
      return;
    }
    if (command == PlayerCommand.launch) _showTouchButtons(false);
    if (command != PlayerCommand.launch) _showTouchButtons(true); // keep them up a while
    _onCommand(command, from: 'touch');
  }

  void _onMouseMove(PointerEvent event) {
    // Finger and pen movement is handled as taps and swipes instead.
    if (event.kind != PointerDeviceKind.mouse) return;
    if (_inGrace) {
      _mouseAnchor = event.position;
      return;
    }
    final anchor = _mouseAnchor ??= event.position;
    if ((event.position - anchor).distance > _mouseThreshold) _exit('mouse moved');
  }

  @override
  void dispose() {
    _errorTimer?.cancel();
    _warmUp?.cancel();
    _pendingExit?.cancel();
    widget.catalog.removeListener(_onCatalogChanged);
    for (final s in _subs) {
      s.cancel();
    }
    _stallTimer?.cancel();
    _overlayTimer?.cancel();
    _touchButtonsTimer?.cancel();
    _playLimitTimer?.cancel();
    _toastTimer?.cancel();
    _launchSlowTimer?.cancel();
    _onlineTimer?.cancel();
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
            onPointerDown: _onPointerDown,
            onPointerUp: _onPointerUp,
            onPointerCancel: (e) => _touchStarts.remove(e.pointer),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_timedOut)
                  const SizedBox.expand()
                else if (_current != null)
                  Video(
                    controller: _video,
                    controls: NoVideoControls,
                    // Fill: no black bars, edges cropped if the shapes differ.
                    fit: widget.settings.fillScreen ? BoxFit.cover : BoxFit.contain,
                    fill: Colors.black,
                  )
                else
                  _Waiting(
                    catalog: widget.catalog,
                    offlineText: _online
                        ? null
                        : widget.offline.count == 0
                        ? 'No internet connection, and no trailers are saved on this '
                              'PC yet.\nTurn on Offline mode in settings to keep '
                              'trailers for times like this.'
                        : 'No internet connection, and none of the saved trailers '
                              'match your current settings.',
                  ),
                IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _dark ? 1 : 0,
                    duration: _dark ? _fadeOut : _fadeIn,
                    curve: Curves.easeInOut,
                    child: const ColoredBox(color: Colors.black),
                  ),
                ),
                if (!_online && _current != null) const _OfflineBadge(),
                if (_current != null && _launching == null)
                  _TitleOverlay(
                    game: _current!.game,
                    showHints: _overlayVisible,
                    rating: _rating,
                    details: _details,
                  ),
                if (_launching != null && _current != null)
                  _LaunchScreen(
                    game: _current!.game,
                    status: _launching!,
                    startedAt: _launchedAt ?? DateTime.now(),
                    expected: _launchExpected,
                    rating: _rating,
                    details: _details,
                    still: _launchStill,
                  ),
                if (_current != null && _launching == null)
                  _CornerTags(
                    game: _current!.game,
                    favorite: widget.favorites.contains(_current!.game.key),
                  ),
                if (_touchButtons && _current != null && _launching == null && !_timedOut)
                  Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (e) => _pointerOnButtons = e.pointer,
                    child: _TouchButtons(
                      favorite: widget.favorites.contains(_current!.game.key),
                      installed: _current!.game.installState != InstallState.notInstalled,
                      onPressed: _onTouchButton,
                    ),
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
      if (favorite) const _Tag(icon: Icons.star_rounded, text: 'Favorite', color: Colors.amber),
      if (game.store == Store.playstation)
        const _Tag(
          icon: Icons.sports_esports,
          text: 'PS5 · Remote Play',
          color: Colors.lightBlueAccent,
        )
      else if (game.isNotInstalled)
        const _Tag(icon: Icons.download_rounded, text: 'Not installed', color: Colors.amber),
    ];
    if (tags.isEmpty) return const SizedBox.shrink();
    return Positioned(
      top: 32,
      right: 32,
      child: IgnorePointer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final t in tags) Padding(padding: const EdgeInsets.only(bottom: 8), child: t),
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

/// Big buttons for touch screens, shown after a tap.
class _TouchButtons extends StatelessWidget {
  final bool favorite;
  final bool installed;
  final void Function(PlayerCommand) onPressed;
  const _TouchButtons({required this.favorite, required this.installed, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    Widget button(IconData icon, String label, PlayerCommand command, {bool main = false}) {
      final size = main ? 96.0 : 72.0;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: main ? Colors.white : Colors.black.withValues(alpha: 0.6),
              shape: const CircleBorder(side: BorderSide(color: Colors.white54, width: 1.5)),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => onPressed(command),
                child: SizedBox(
                  width: size,
                  height: size,
                  child: Icon(icon, size: size * 0.5, color: main ? Colors.black : Colors.white),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                shadows: [Shadow(blurRadius: 6)],
              ),
            ),
          ],
        ),
      );
    }

    return Stack(
      children: [
        const Positioned.fill(
          child: IgnorePointer(child: ColoredBox(color: Color(0x55000000))),
        ),
        Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              button(Icons.skip_previous_rounded, 'Previous', PlayerCommand.previous),
              button(
                favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                favorite ? 'Unstar' : 'Star',
                PlayerCommand.favorite,
              ),
              button(
                installed ? Icons.play_arrow_rounded : Icons.download_rounded,
                installed ? 'Play' : 'Get it',
                PlayerCommand.launch,
                main: true,
              ),
              button(Icons.settings_rounded, 'Settings', PlayerCommand.settings),
              button(Icons.skip_next_rounded, 'Next', PlayerCommand.next),
            ],
          ),
        ),
        Positioned(
          top: 24,
          right: 24,
          child: button(Icons.close_rounded, 'Close', PlayerCommand.exit),
        ),
      ],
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
            child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 16)),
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

  /// The button hints show for a few seconds per trailer; the rest of the
  /// card (name, system, rating) stays while it plays.
  final bool showHints;
  final SteamRating? rating;
  final SteamDetails? details;
  const _TitleOverlay({required this.game, required this.showHints, this.rating, this.details});

  String get _hint => switch (game.action) {
    LaunchAction.play => 'Ⓐ play',
    LaunchAction.install => 'Ⓐ install',
    LaunchAction.openInWinhanced => 'Ⓐ open in Winhanced',
  };

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    const anim = Duration(milliseconds: 400);
    final rating = this.rating;
    return Positioned(
      left: 40,
      bottom: 40,
      child: IgnorePointer(
        child: ClipRRect(
          // Clip instead of borderRadius: rounded corners can't be combined
          // with a one-sided border.
          borderRadius: BorderRadius.circular(8),
          child: AnimatedContainer(
            duration: anim,
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: showHints ? 12 : 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: showHints ? 0.6 : 0.45),
              border: Border(left: BorderSide(color: accent, width: 4)),
            ),
            child: AnimatedSize(
              duration: anim,
              alignment: Alignment.bottomLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedDefaultTextStyle(
                    duration: anim,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: showHints ? 26 : 18,
                      fontWeight: FontWeight.w600,
                    ),
                    child: Text(game.title),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: gameColor(game).withValues(alpha: 0.3),
                          border: Border.all(color: gameColor(game)),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          game.systemLabel,
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                        ),
                      ),
                      if (details != null && details!.label.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        Text(
                          details!.label,
                          style: const TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ],
                      if (rating != null) ...[
                        const SizedBox(width: 10),
                        const Icon(Icons.thumb_up_alt_outlined, color: Colors.white70, size: 15),
                        const SizedBox(width: 4),
                        Text(
                          rating.label,
                          style: const TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ],
                    ],
                  ),
                  if (showHints) ...[
                    const SizedBox(height: 8),
                    Text(
                      '$_hint  ·  ◀ ▶ browse  ·  ▲ ▼ which games  ·  Ⓨ favorite',
                      style: const TextStyle(color: Colors.white70, fontSize: 15),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown the moment Ⓐ is pressed, until the game or install page appears:
/// the trailer fades out behind it, and the game's details fill the wait.
class _LaunchScreen extends StatefulWidget {
  final Game game;
  final String status;
  final DateTime startedAt;
  final Duration expected;
  final SteamRating? rating;
  final SteamDetails? details;
  final Uint8List? still;
  const _LaunchScreen({
    required this.game,
    required this.status,
    required this.startedAt,
    required this.expected,
    this.rating,
    this.details,
    this.still,
  });

  @override
  State<_LaunchScreen> createState() => _LaunchScreenState();
}

class _LaunchScreenState extends State<_LaunchScreen> {
  /// Moves the bar along.
  late final Timer _tick = Timer.periodic(
    const Duration(milliseconds: 100),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final game = widget.game;
    final status = widget.status;
    final still = widget.still;
    final details = widget.details;
    final rating = widget.rating;
    final progress = LaunchTimes.progress(
      DateTime.now().difference(widget.startedAt),
      widget.expected,
    );
    final kicker = switch (game.action) {
      LaunchAction.play => 'LAUNCHING',
      LaunchAction.install => 'GET IT',
      LaunchAction.openInWinhanced => 'OPENING',
    };
    final platform = gameColor(game);
    Widget chip(String text, {IconData? icon, bool strong = false}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: strong ? platform.withValues(alpha: 0.3) : Colors.white.withValues(alpha: 0.08),
        border: Border.all(color: strong ? platform : Colors.white24),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: Colors.white70, size: 16),
            const SizedBox(width: 6),
          ],
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 15)),
        ],
      ),
    );
    final description = details?.description;
    return Positioned.fill(
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOut,
          builder: (context, t, child) => Opacity(opacity: t, child: child),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Colors.black),
              if (still != null)
                ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Image.memory(still, fit: BoxFit.cover, gaplessPlayback: true),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.black.withValues(alpha: 0.88),
                      Colors.black.withValues(alpha: 0.55),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(80, 48, 80, 64),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kicker,
                      style: TextStyle(
                        color: accent,
                        fontSize: 16,
                        letterSpacing: 4,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      game.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 48,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        chip(game.systemLabel, strong: true),
                        if (details != null && details.label.isNotEmpty) chip(details.label),
                        if (details?.developer != null)
                          chip(details!.developer!, icon: Icons.business_outlined),
                        if (rating != null) chip(rating.label, icon: Icons.thumb_up_alt_outlined),
                        if (details?.metacritic != null)
                          chip('Metacritic ${details!.metacritic}', icon: Icons.star_outline),
                      ],
                    ),
                    if (description != null) ...[
                      const SizedBox(height: 20),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 780),
                        child: Text(
                          description,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70, fontSize: 18, height: 1.45),
                        ),
                      ),
                    ],
                    const SizedBox(height: 36),
                    SizedBox(
                      width: 420,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          color: accent,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(status, style: const TextStyle(color: Colors.white70, fontSize: 16)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small corner note while playing saved trailers without internet.
class _OfflineBadge extends StatelessWidget {
  const _OfflineBadge();

  @override
  Widget build(BuildContext context) {
    return const Positioned(
      top: 32,
      left: 32,
      child: IgnorePointer(
        child: Opacity(
          opacity: 0.6,
          child: Row(
            children: [
              Icon(Icons.cloud_off, color: Colors.white, size: 18),
              SizedBox(width: 6),
              Text('Offline · saved trailers', style: TextStyle(color: Colors.white, fontSize: 14)),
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

  /// Shown instead once the catalog is done, when offline.
  final String? offlineText;
  const _Waiting({required this.catalog, this.offlineText});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: catalog,
      builder: (context, _) {
        final (text, busy) = switch (catalog.status) {
          CatalogStatus.idle || CatalogStatus.loadingLibrary => ('Loading your library…', true),
          CatalogStatus.findingTrailers => (
            'Finding trailers… ${catalog.checkedGames} of ${catalog.totalGames} games checked',
            true,
          ),
          CatalogStatus.failed => (catalog.message ?? 'Something went wrong.', false),
          CatalogStatus.done => (
            offlineText ?? catalog.message ?? 'None of your games have a trailer we could play.',
            false,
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
