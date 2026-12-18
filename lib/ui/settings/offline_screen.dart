import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/catalog.dart';
import '../../services/offline_sync.dart';

enum _Filter { all, saved, queued, failed, hidden }

/// Offline mode's own screen: the download progress, and every game's
/// trailer grouped by platform, with what happened to it. Games can be
/// searched and checked; checked games get "Delete trailer" (removes the
/// file, won't download again) and "Don't play" (never shown), which are
/// separate on purpose.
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
  final _selected = <String>{};
  final _search = TextEditingController();
  var _query = '';
  var _busy = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static bool _matches(_Filter f, OfflineItem i) => switch (f) {
    _Filter.all => true,
    _Filter.saved => i.state == OfflineItemState.saved,
    _Filter.queued => i.state == OfflineItemState.queued || i.state == OfflineItemState.downloading,
    _Filter.failed => i.state == OfflineItemState.failed,
    _Filter.hidden => i.hidden || i.state == OfflineItemState.deleted,
  };

  bool _found(OfflineItem i) =>
      _query.isEmpty ||
      i.title.toLowerCase().contains(_query) ||
      i.system.toLowerCase().contains(_query);

  Future<void> _act(Future<void> Function(List<OfflineItem>) action) async {
    final chosen = widget.sync.items.where((i) => _selected.contains(i.key)).toList();
    if (chosen.isEmpty) return;
    setState(() => _busy = true);
    await action(chosen);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selected.clear();
    });
  }

  Future<void> _delete() async {
    final n = _selected.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $n trailer${n == 1 ? '' : 's'}?'),
        content: const Text(
          'The saved video is removed from this device and won\'t download again. '
          'The game can still play by streaming unless you also choose "Don\'t play".',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _act((items) => widget.sync.deleteGames({for (final i in items) i.key}));
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_selected.isNotEmpty) {
            setState(_selected.clear);
          } else {
            Navigator.maybePop(context);
          }
        },
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.sync, widget.sync.store, widget.sync.hidden]),
        builder: (context, _) {
          final all = widget.sync.items;
          return Scaffold(
            appBar: AppBar(title: const Text('Offline trailers')),
            body: _body(context, all),
            bottomNavigationBar: _selected.isEmpty ? null : _actions(context, all),
          );
        },
      ),
    );
  }

  /// The bar that appears once games are checked.
  Widget _actions(BuildContext context, List<OfflineItem> all) {
    final chosen = all.where((i) => _selected.contains(i.key)).toList();
    final anySaved = chosen.any((i) => i.state == OfflineItemState.saved);
    final anyDeleted = chosen.any((i) => i.state == OfflineItemState.deleted);
    final allHidden = chosen.isNotEmpty && chosen.every((i) => i.hidden);
    return Material(
      elevation: 8,
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('${_n(chosen.length)} selected'),
              if (anySaved)
                FilledButton.icon(
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete trailer'),
                  onPressed: _busy ? null : _delete,
                ),
              if (anyDeleted)
                OutlinedButton.icon(
                  icon: const Icon(Icons.download),
                  label: const Text('Allow download again'),
                  onPressed: _busy
                      ? null
                      : () =>
                            _act((items) => widget.sync.allowAgain({for (final i in items) i.key})),
                ),
              OutlinedButton.icon(
                icon: Icon(allHidden ? Icons.visibility : Icons.visibility_off),
                label: Text(allHidden ? 'Play again' : 'Don\'t play'),
                onPressed: _busy
                    ? null
                    : () => _act((items) => widget.sync.setHidden(items, !allHidden)),
              ),
              TextButton(onPressed: () => setState(_selected.clear), child: const Text('Cancel')),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, List<OfflineItem> all) {
    final theme = Theme.of(context);
    final sync = widget.sync;
    int count(_Filter f) => all.where((i) => _matches(f, i)).length;
    final searching = _query.isNotEmpty;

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
    // open ones (thousands of games stay fast). A search opens them all.
    final rows = <Widget Function()>[];
    for (final name in names) {
      final games = groups[name]!;
      final shown = games.where((i) => _matches(_filter, i) && _found(i)).toList()
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      if (shown.isEmpty) continue;
      final open = searching || _open.contains(name);
      rows.add(
        () => _GroupHeader(
          name: name,
          games: games,
          open: open,
          onTap: () => setState(() => _open.contains(name) ? _open.remove(name) : _open.add(name)),
        ),
      );
      if (open) {
        for (final i in shown) {
          rows.add(
            () => _GameRow(
              item: i,
              selected: _selected.contains(i.key),
              onChanged: (v) => setState(() => v ? _selected.add(i.key) : _selected.remove(i.key)),
            ),
          );
        }
      }
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      itemCount: 3 + (rows.isEmpty ? 1 : rows.length),
      itemBuilder: (context, index) {
        if (index == 0) return _Summary(sync: sync, onDownloadNow: widget.onDownloadNow);
        if (index == 1) {
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search games or platforms',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() {
                          _search.clear();
                          _query = '';
                        }),
                      ),
              ),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            ),
          );
        }
        if (index == 2) {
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
                  ButtonSegment(
                    value: _Filter.hidden,
                    label: Text('Hidden or deleted (${_n(count(_Filter.hidden))})'),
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
        return rows[index - 3]();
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

/// One game: a check box (Ⓐ / Enter / click toggles it), its title and
/// what happened to its trailer.
class _GameRow extends StatelessWidget {
  final OfflineItem item;
  final bool selected;
  final ValueChanged<bool> onChanged;

  const _GameRow({required this.item, required this.selected, required this.onChanged});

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
      OfflineItemState.deleted => (
        Icon(Icons.delete_outline, color: theme.disabledColor),
        'Deleted: won\'t download again',
      ),
      OfflineItemState.notSaving => (
        Icon(Icons.remove_circle_outline, color: theme.disabledColor),
        'Not downloading',
      ),
    };
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 8, right: 8),
      selected: selected,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeFocus(
            child: Checkbox(value: selected, onChanged: (v) => onChanged(v ?? false)),
          ),
          const SizedBox(width: 4),
          icon,
        ],
      ),
      title: Text(item.title),
      subtitle: Text(item.hidden ? '$status · Don\'t play' : status),
      trailing: item.hidden ? const Icon(Icons.visibility_off, size: 18) : null,
      onTap: () => onChanged(!selected),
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
