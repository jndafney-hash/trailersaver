import 'package:material_ui/material_ui.dart';

import '../../core/models/store.dart';
import '../../core/result.dart';
import '../../platform/windows_screensaver.dart';
import '../../services/favorites_store.dart';
import '../../services/settings_store.dart';
import '../app_theme.dart';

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
    this.error,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _apiKey = TextEditingController(text: widget.initial.steamApiKey);
  late final _steamId = TextEditingController(text: widget.initial.steamId);
  late bool _soundOn = widget.initial.soundOn;
  late double _volume = widget.initial.volume;
  late int _screensaverMinutes = widget.initial.screensaverMinutes;
  late int _playMinutes = widget.initial.playMinutes;
  late bool _discoveryMode = widget.initial.discoveryMode;
  late bool _favoritesOnly = widget.initial.favoritesOnly;
  late Set<Store> _disabledStores = {...widget.initial.disabledStores};
  late AccentColor _accent = AccentColor.byName(widget.initial.accentColor);
  late AppearanceMode _mode = AppearanceMode.byName(widget.initial.appearanceMode);
  bool _hideKey = true;
  late final Future<Map<Store, int>> _counts = widget.storeCounts();

  Settings get _current => widget.initial.copyWith(
        steamApiKey: _apiKey.text.trim(),
        steamId: _steamId.text.trim(),
        soundOn: _soundOn,
        volume: _volume,
        screensaverMinutes: _screensaverMinutes,
        playMinutes: _playMinutes,
        discoveryMode: _discoveryMode,
        favoritesOnly: _favoritesOnly,
        disabledStores: _disabledStores,
        accentColor: _accent.name,
        appearanceMode: _mode.name,
      );

  void _setAppearance({AccentColor? accent, AppearanceMode? mode}) {
    setState(() {
      _accent = accent ?? _accent;
      _mode = mode ?? _mode;
    });
    widget.onAppearanceChanged(_current);
  }

  bool get _canStart => widget.winhancedFound || _current.hasSteamAccount;

  void _toast(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _start() {
    if (!_canStart) {
      _toast('Winhanced wasn\'t found. Enter your Steam API key and Steam ID instead.');
      return;
    }
    widget.onStart(_current);
  }

  Future<void> _installScreensaver() async {
    if (!_canStart) {
      _toast('Winhanced wasn\'t found. Enter your Steam API key and Steam ID first.');
      return;
    }
    await widget.onSave(_current);
    final result = await WindowsScreensaver.install(idleMinutes: _screensaverMinutes);
    if (!mounted) return;
    _toast(switch (result) {
      Ok() => 'TrailerSaver is now your screensaver. It starts after '
          '$_screensaverMinutes minute${_screensaverMinutes == 1 ? '' : 's'} idle.',
      Err(:final failure) => failure.message,
    });
  }

  Future<void> _disableScreensaver() async {
    final result = await WindowsScreensaver.disable();
    if (!mounted) return;
    _toast(result.isOk ? 'Windows screensaver turned off.' : result.failureOrNull!.message);
  }

  @override
  void dispose() {
    _apiKey.dispose();
    _steamId.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 32, bottom: 8),
          child: Text(text, style: theme.textTheme.titleLarge),
        );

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
                    'any other key or button stops.',
                    style: theme.textTheme.bodyMedium),
                if (widget.error != null) ...[
                  const SizedBox(height: 16),
                  Card(
                    color: theme.colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(widget.error!,
                          style: TextStyle(color: theme.colorScheme.onErrorContainer)),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow),
                  label: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Text('Start', style: TextStyle(fontSize: 18)),
                  ),
                  onPressed: _start,
                ),

                // ── Library ──────────────────────────────────────────────
                heading('Library'),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(widget.winhancedFound ? Icons.check_circle : Icons.info_outline,
                      color: widget.winhancedFound ? Colors.green : null),
                  title: Text(widget.winhancedFound
                      ? 'Using your Winhanced library'
                      : 'Winhanced not found on this PC'),
                  subtitle: Text(widget.winhancedFound
                      ? 'Every store Winhanced knows about. Read-only: TrailerSaver never changes it.'
                      : 'Enter a Steam account below to use your Steam library instead.'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Discovery Mode'),
                  subtitle: Text(_discoveryMode
                      ? 'On: every game you own. Games that aren\'t installed are tagged; '
                          'Enter / Ⓐ installs them (Steam) or opens Winhanced.'
                      : 'Off: only installed games, so Enter / Ⓐ always starts playing.'),
                  value: _discoveryMode,
                  onChanged: (v) => setState(() => _discoveryMode = v),
                ),

                // ── Systems ──────────────────────────────────────────────
                heading('Systems'),
                Text('Choose which stores and systems play trailers.',
                    style: theme.textTheme.bodyMedium),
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
                            title: Text(counts[store] == null
                                ? store.label
                                : '${store.label}  (${counts[store]})'),
                            subtitle: store == Store.playstation
                                ? const Text('Plays on your PS5: Enter / Ⓐ opens Winhanced '
                                    'to start Remote Play')
                                : store == Store.emulated
                                    ? const Text('Trailers need downloaded videos (ES-DE), '
                                        'coming later')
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

                // ── Favorites ───────────────────────────────────────────
                heading('Favorites'),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Favorites only'),
                  subtitle: const Text('Play only trailers you starred with Ⓨ or F.'),
                  value: _favoritesOnly,
                  onChanged: (v) => setState(() => _favoritesOnly = v),
                ),
                ListenableBuilder(
                  listenable: widget.favorites,
                  builder: (context, _) {
                    final items = widget.favorites.items;
                    if (items.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('No favorites yet. Press Ⓨ (or F) while a trailer plays.'),
                      );
                    }
                    return Card(
                      child: Column(
                        children: [
                          for (final f in items)
                            ListTile(
                              dense: true,
                              leading: const Icon(Icons.star_rounded, color: Colors.amber),
                              title: Text(f.title),
                              subtitle: Text(f.system),
                              trailing: IconButton(
                                tooltip: 'Remove from favorites',
                                icon: const Icon(Icons.close),
                                onPressed: () => widget.favorites.remove(f.key),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),

                // ── Steam account (optional) ─────────────────────────────
                heading(widget.winhancedFound ? 'Steam account (optional)' : 'Steam account'),
                Text(
                    widget.winhancedFound
                        ? 'Only used if the Winhanced library can\'t be read.'
                        : 'Needed to load your Steam games.',
                    style: theme.textTheme.bodyMedium),
                const SizedBox(height: 12),
                TextField(
                  controller: _apiKey,
                  obscureText: _hideKey,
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
                  decoration: const InputDecoration(
                    labelText: 'Steam ID or profile URL',
                    helperText: 'e.g. 76561198000000000 or steamcommunity.com/id/yourname. '
                        'Your profile\'s "Game details" must be Public.',
                    helperMaxLines: 2,
                    border: OutlineInputBorder(),
                  ),
                ),

                // ── Appearance ───────────────────────────────────────────
                heading('Appearance'),
                SegmentedButton<AppearanceMode>(
                  segments: [
                    for (final m in AppearanceMode.values)
                      ButtonSegment(value: m, label: Text(m.label)),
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
                                color: a == _accent
                                    ? theme.colorScheme.onSurface
                                    : Colors.transparent,
                              ),
                            ),
                            child: a == _accent
                                ? const Icon(Icons.check, color: Colors.white)
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('Also used for the game name card on trailers.',
                    style: theme.textTheme.bodySmall),

                // ── Sound ────────────────────────────────────────────────
                heading('Sound'),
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

                // ── Play time ────────────────────────────────────────────
                heading('Play time'),
                Row(
                  children: [
                    const Expanded(
                      child: Text('Stop trailers after this long. The screen then goes '
                          'black so your monitor can switch off as usual.'),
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

                // ── Windows screensaver ──────────────────────────────────
                if (WindowsScreensaver.isSupported) ...[
                  heading('Windows screensaver'),
                  Text('Start TrailerSaver automatically when the PC is idle. '
                      'Keep this folder where it is: Windows runs the app from here.',
                      style: theme.textTheme.bodyMedium),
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
                        onChanged: (v) => setState(() => _screensaverMinutes = v ?? 5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.desktop_windows),
                        label: const Text('Use as my screensaver'),
                        onPressed: _installScreensaver,
                      ),
                      OutlinedButton(
                        onPressed: _disableScreensaver,
                        child: const Text('Turn screensaver off'),
                      ),
                      TextButton(
                        onPressed: WindowsScreensaver.openWindowsSettings,
                        child: const Text('Open Windows screensaver settings'),
                      ),
                    ],
                  ),
                ],

                const SizedBox(height: 32),
                TextButton(
                  onPressed: () async {
                    await widget.onClearCache();
                    if (context.mounted) {
                      _toast('Cache cleared. Trailers will be looked up again on the next start.');
                    }
                  },
                  child: const Text('Refresh trailers (clear cache)'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
