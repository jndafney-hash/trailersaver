import 'package:material_ui/material_ui.dart';

import '../../services/settings_store.dart';

/// First-run and settings screen: Steam credentials, sound, start button.
class SettingsScreen extends StatefulWidget {
  final Settings initial;
  final String? error;
  final ValueChanged<Settings> onStart;
  final Future<void> Function() onClearCache;

  const SettingsScreen({
    super.key,
    required this.initial,
    required this.onStart,
    required this.onClearCache,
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
  bool _hideKey = true;

  Settings get _current => widget.initial.copyWith(
        steamApiKey: _apiKey.text.trim(),
        steamId: _steamId.text.trim(),
        soundOn: _soundOn,
        volume: _volume,
      );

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
                Text('Plays trailers of the games you own. Press Enter or click '
                    'to play the game on screen; press any other key or move the '
                    'mouse to stop.',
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
