import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/catalog.dart';
import '../../services/offline_sync.dart';

enum _Filter { all, saved, queued, failed }

/// Offline mode's own screen: the download progress, and every game's
/// trailer grouped by platform, with what happened to it (downloaded,
/// downloading, waiting, or why it couldn't be saved).
class OfflineScreen extends StatefulWidget {
  final OfflineSync sync;

  /// Null when offline mode is off.
  final VoidCallback? onDownloadNow;

  const OfflineScreen({super.key, required this.sync, required this.onDownloadNow});

  @override
  State<OfflineScreen> createState() => _OfflineScreenState();
}

class _OfflineScreenState extends State<OfflineScreen> {
  var _filter = _Filter.all;
  final _open = <String>{};

  static bool _matches(_Filter f, OfflineItem i) => switch (f) {
    _Filter.all => true,
    _Filter.saved => i.state == OfflineItemState.saved,
    _Filter.queued => i.state == OfflineItemState.queued || i.state == OfflineItemState.downloading,
    _Filter.failed => i.state == OfflineItemState.failed,
  };

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.maybePop(context),
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Offline trailers')),
        body: ListenableBuilder(
          listenable: Listenable.merge([widget.sync, widget.sync.store]),
          builder: (context, _) => _body(context),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    final sync = widget.sync;
    final all = sync.items;
    int count(_Filter f) => all.where((i) => _matches(f, i)).length;

    // Platforms, biggest first; games A–Z inside each.
    final groups = <String, List<OfflineItem>>{};
    for (final i in all) {
      groups.putIfAbsent(i.system, () => []).add(i);
    }
    final names = groups.keys.toList()
      ..sort((a, b) {
        final c = groups[b]!.length.compareTo(groups[a]!.length);
        return c != 0 ? c : a.toLowerCase().compareTo(b.toLowerCase());
      });

    // One flat, lazily built list: platform headers, and the games of the
    // open ones (thousands of games stay fast).
    final rows = <Widget Function()>[];
    for (final name in names) {
      final games = groups[name]!;
      final shown = games.where((i) => _matches(_filter, i)).toList()
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      if (shown.isEmpty) continue;
      final open = _open.contains(name);
      rows.add(
        () => _GroupHeader(
          name: name,
          games: games,
          open: open,
          onTap: () => setState(() => open ? _open.remove(name) : _open.add(name)),
        ),
      );
      if (open) {
        for (final i in shown) {
          rows.add(() => _GameRow(item: i));
        }
      }
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      itemCount: 2 + (rows.isEmpty ? 1 : rows.length),
      itemBuilder: (context, index) {
        if (index == 0) return _Summary(sync: sync, onDownloadNow: widget.onDownloadNow);
        if (index == 1) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<_Filter>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: _Filter.all, label: Text('All (${_n(all.length)})')),
                  ButtonSegment(
                    value: _Filter.saved,
                    label: Text('Downloaded (${_n(count(_Filter.saved))})'),
                  ),
                  ButtonSegment(
                    value: _Filter.queued,
                    label: Text('Waiting (${_n(count(_Filter.queued))})'),
                  ),
                  ButtonSegment(
                    value: _Filter.failed,
                    label: Text('Failed (${_n(count(_Filter.failed))})'),
                  ),
                ],
                selected: {_filter},
                onSelectionChanged: (s) => setState(() => _filter = s.first),
              ),
            ),
          );
        }
        if (rows.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              all.isEmpty
                  ? 'Nothing yet. Turn on offline mode in settings and press "Download now".'
                  : 'No games here.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          );
        }
        return rows[index - 2]();
      },
    );
  }
}

/// Progress bar, what's downloading now, and Download now / Stop.
class _Summary extends StatelessWidget {
  final OfflineSync sync;
  final VoidCallback? onDownloadNow;

  const _Summary({required this.sync, required this.onDownloadNow});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = sync.progress;
    final left = p.total - p.saved - p.failed;
    final scanning = sync.scanning;
    final looking =
        scanning != null &&
        (scanning.status == CatalogStatus.findingTrailers ||
            scanning.status == CatalogStatus.loadingLibrary);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              p.total == 0
                  ? 'Saved on this device: ${_n(sync.store.count)}'
                  : 'Trailers downloaded: ${_n(p.saved)} of ${_n(p.total)}'
                        '${left > 0 ? ' · ${_n(left)} to go' : ' · all done'}'
                        '${p.failed > 0 ? ' · ${_n(p.failed)} can\'t be saved' : ''}',
              style: theme.textTheme.titleMedium,
            ),
            if (p.total > 0) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  minHeight: 12,
                  value: ((p.saved + p.failed) / p.total).clamp(0, 1),
                ),
              ),
            ],
            if (sync.current != null) ...[
              const SizedBox(height: 8),
              Text('Downloading now: ${sync.current}', style: theme.textTheme.bodyMedium),
            ],
            if (looking) ...[
              const SizedBox(height: 4),
              Text(
                'Still checking your library (${_n(scanning.checkedGames)} of '
                '${_n(scanning.totalGames)} games), so the total may grow.',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (sync.full) ...[
              const SizedBox(height: 4),
              Text(
                'Storage limit reached: new trailers aren\'t being saved.',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: sync.busy
                  ? OutlinedButton.icon(
                      autofocus: true,
                      icon: const Icon(Icons.stop),
                      label: const Text('Stop'),
                      onPressed: sync.stop,
                    )
                  : FilledButton.tonalIcon(
                      autofocus: true,
                      icon: const Icon(Icons.download),
                      label: const Text('Download now'),
                      onPressed: onDownloadNow,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Steam · 120 of 300 downloaded · 3 failed", opens and closes its games.
class _GroupHeader extends StatelessWidget {
  final String name;
  final List<OfflineItem> games;
  final bool open;
  final VoidCallback onTap;

  const _GroupHeader({
    required this.name,
    required this.games,
    required this.open,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final saved = games.where((i) => i.state == OfflineItemState.saved).length;
    final failed = games.where((i) => i.state == OfflineItemState.failed).length;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          onTap: onTap,
          leading: Icon(open ? Icons.expand_more : Icons.chevron_right),
          title: Text(name, style: theme.textTheme.titleMedium),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_n(saved)} of ${_n(games.length)} downloaded'
                '${failed > 0 ? ' · ${_n(failed)} failed' : ''}',
              ),
              const SizedBox(height: 4),
              LinearProgressIndicator(value: games.isEmpty ? 0 : saved / games.length),
            ],
          ),
        ),
      ),
    );
  }
}

class _GameRow extends StatelessWidget {
  final OfflineItem item;

  const _GameRow({required this.item});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (Widget icon, String status) = switch (item.state) {
      OfflineItemState.saved => (const Icon(Icons.check_circle, color: Colors.green), 'Downloaded'),
      OfflineItemState.downloading => (
        const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
        'Downloading now…',
      ),
      OfflineItemState.queued => (
        Icon(Icons.schedule, color: theme.disabledColor),
        'Waiting to download',
      ),
      OfflineItemState.failed => (
        Icon(Icons.error_outline, color: theme.colorScheme.error),
        item.reason ?? 'Couldn\'t be saved',
      ),
    };
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 32, right: 8),
      leading: icon,
      title: Text(item.title),
      subtitle: Text(status),
      // Focusable, so a controller can scroll through the list.
      onTap: () {},
    );
  }
}

String _n(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}
