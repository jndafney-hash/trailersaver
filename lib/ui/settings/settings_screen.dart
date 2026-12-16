import 'package:material_ui/material_ui.dart';

import '../../core/result.dart';
import '../../platform/windows_screensaver.dart';
import '../../services/settings_store.dart';

/// First-run and settings screen: Steam credentials, sound, start button.
class SettingsScreen extends StatefulWidget {
  final Settings initial;
  final String? error;
  final ValueChanged<Settings> onStart;
  final Future<void> Function() onClearCache;

  /// Saves settings without starting (used before installing the screensaver).
  final Future<void> Function(Settings) onSave;

  const SettingsScreen({
    super.key,
    required this.initial,
    required this.onStart,
    required this.onClearCache,
    required this.onSave,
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
  bool _hideKey = true;

  Settings get _current => widget.initial.copyWith(
        steamApiKey: _apiKey.text.trim(),
        steamId: _steamId.text.trim(),
        soundOn: _soundOn,
        volume: _volume,
        screensaverMinutes: _screensaverMinutes,
        playMinutes: _playMinutes,
        discoveryMode: _discoveryMode,
      );

  void _toast(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _installScreensaver() async {
    if (!_current.isConfigured) {
      _toast('Enter your Steam API key and Steam ID first.');
      return;
    }
    await widget.onSave(_current);
    final result =
        await WindowsScreensaver.install(idleMinutes: _screensaverMinutes);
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
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('TrailerSaver', style: theme.textTheme.displaySmall),
                const SizedBox(height: 8),
                Text('Plays trailers of the games you own. Enter, controller Ⓐ '
                    'or a click plays the game on screen; left/right (arrow keys '
                    'or D-pad) skips between trailers; any other key or button, '
                    'or moving the mouse, stops.',
                    style: theme.textTheme.bodyMedium),
                const SizedBox(height: 32),
                Text('Steam', style: theme.textTheme.titleLarge),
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
                const SizedBox(height: 32),
                Text('Library', style: theme.textTheme.titleLarge),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Discovery Mode'),
                  subtitle: Text(_discoveryMode
                      ? 'On: trailers for every game you own. Games that aren\'t '
                          'installed are tagged, and Enter/Ⓐ opens Steam\'s install screen.'
                      : 'Off: only installed games, so Enter/Ⓐ always starts playing.'),
                  value: _discoveryMode,
                  onChanged: (v) => setState(() => _discoveryMode = v),
                ),
                const SizedBox(height: 16),
                Text('Sound', style: theme.textTheme.titleLarge),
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
                const SizedBox(height: 32),
                Text('Play time', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Expanded(
                      child: Text('Stop trailers after this long. The screen then '
                          'goes black so your monitor can switch off as usual.'),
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
                if (WindowsScreensaver.isSupported) ...[
                  const SizedBox(height: 32),
                  Text('Windows screensaver', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 8),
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
                const SizedBox(height: 32),
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow),
                  label: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Text('Start', style: TextStyle(fontSize: 18)),
                  ),
                  onPressed: () => widget.onStart(_current),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () async {
                    await widget.onClearCache();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('Cache cleared. Your library and trailers '
                              'will be fetched again on the next start.')));
                    }
                  },
                  child: const Text('Refresh library (clear cache)'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
