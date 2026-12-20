import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/catalog.dart';
import '../../services/offline_sync.dart';
import '../controller_navigation.dart';

enum _Filter {
  all('All'),
  saved('Downloaded'),
  queued('Waiting'),
  failed('Failed'),
  hidden('Hidden'),
  skipped('Not downloading');

  final String label;
  const _Filter(this.label);
}

/// Every game's trailer, grouped by platform, with what happened to it
/// (downloaded, downloading, waiting, failed and why, not downloading).
/// Games can be searched and selected: delete a saved trailer, hide a game
/// so it never plays, or retry a failed download. Each is separate.
class OfflineScreen extends StatefulWidget {
  final OfflineSync sync;

  /// Starts looking through the library (and downloading, if offline mode
  /// is on).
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

  OfflineSync get _sync => widget.sync;

  static bool _matches(_Filter f, OfflineItem i) => switch (f) {
    _Filter.all => true,
    _Filter.saved => i.state == OfflineItemState.saved,
    _Filter.queued => i.state == OfflineItemState.queued || i.state == OfflineItemState.downloading,
    _Filter.failed => i.state == OfflineItemState.failed,
    _Filter.hidden => i.hidden,
    _Filter.skipped => _notDownloading(i),
  };

  static bool _notDownloading(OfflineItem i) =>
      i.state == OfflineItemState.deleted || i.state == OfflineItemState.notSaving;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toast(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _toggle(String key) =>
      setState(() => _selected.contains(key) ? _selected.remove(key) : _selected.add(key));

  /// The selection, or [fallback] (the focused game) when nothing is selected.
  List<OfflineItem> _targets([OfflineItem? fallback]) {
    if (_selected.isEmpty) return [?fallback];
    return _sync.items.where((i) => _selected.contains(i.key)).toList();
  }

  String _games(int n) => n == 1 ? '1 game' : '${_n(n)} games';

  Future<void> _delete(List<OfflineItem> items) async {
    final saved = items.where((i) => i.state == OfflineItemState.saved).toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(saved.length == 1 ? 'Delete "${saved.single.title}"?' : 'Delete trailers?'),
        content: Text(
          '${saved.length == 1 ? 'Its saved trailer is' : 'The saved trailers of ${_games(saved.length)} are'} '
          'removed from this device and won\'t download again (you can allow that later). '
          'The game still plays, streamed, when you\'re online. To stop it playing, use '
          '"Hide" instead.',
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
    await _sync.deleteGames({for (final i in saved) i.key});
    setState(_selected.clear);
    _toast(
      'Deleted ${saved.length == 1 ? 'the trailer of ${saved.single.title}' : '${saved.length} trailers'}.',
    );
  }

  Future<void> _hide(List<OfflineItem> items, bool hide) async {
    final keys = items.map((i) => i.key).toList();
    await _sync.setHidden(items, hide);
    setState(_selected.clear);
    _toast(
      hide
          ? '${_games(keys.length)} hidden: ${keys.length == 1 ? 'it' : 'they'} won\'t play.'
          : '${_games(keys.length)} will play again.',
    );
  }

  void _retry(List<OfflineItem> items) {
    final n = _sync.retry(items.where((i) => i.state == OfflineItemState.failed).map((i) => i.key));
    setState(_selected.clear);
    _toast(n == 0 ? 'Nothing to retry.' : 'Trying ${_games(n)} again.');
  }

  Future<void> _allow(List<OfflineItem> items) async {
    final keys = {for (final i in items.where((i) => i.state == OfflineItemState.deleted)) i.key};
    await _sync.allowAgain(keys);
    setState(_selected.clear);
    _toast('${_games(keys.length)} can download again.');
  }

  /// What can be done with [items], for the bar and the Ⓨ menu.
  List<(IconData, String, VoidCallback)> _actions(List<OfflineItem> items) {
    if (items.isEmpty) return const [];
    final saved = items.where((i) => i.state == OfflineItemState.saved).length;
    final failed = items.where((i) => i.state == OfflineItemState.failed).length;
    final blocked = items.where((i) => i.state == OfflineItemState.deleted).length;
    final allHidden = items.every((i) => i.hidden);
    return [
      if (saved > 0)
        (
          Icons.delete_outline,
          saved == items.length && saved == 1 ? 'Delete trailer' : 'Delete trailers ($saved)',
          () => _delete(items),
        ),
      if (allHidden)
        (Icons.visibility, 'Unhide (play again)', () => _hide(items, false))
      else
        (Icons.visibility_off, 'Hide (never play)', () => _hide(items, true)),
      if (failed > 0)
        (Icons.refresh, 'Retry download${failed > 1 ? ' ($failed)' : ''}', () => _retry(items)),
      if (blocked > 0)
        (Icons.download, 'Allow download${blocked > 1 ? ' ($blocked)' : ''}', () => _allow(items)),
    ];
  }

  /// Ⓨ / Menu key / Delete: the actions as a list a controller can use.
  Future<void> _showActions([OfflineItem? focused]) async {
    final items = _targets(focused);
    final actions = _actions(items);
    if (actions.isEmpty) return;
    final chosen = await showDialog<VoidCallback>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(items.length == 1 ? items.single.title : '${_games(items.length)} selected'),
        children: [
          for (final (i, (icon, label, run)) in actions.indexed)
            ListTile(
              autofocus: i == 0,
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.pop(context, run),
            ),
          if (_selected.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('Clear selection'),
              onTap: () => Navigator.pop(context, () => setState(_selected.clear)),
            ),
        ],
      ),
    );
    chosen?.call();
  }

  static final _actionKeys = <ShortcutActivator>[
    const SingleActivator(LogicalKeyboardKey.contextMenu),
    const SingleActivator(LogicalKeyboardKey.gameButtonY),
    const SingleActivator(LogicalKeyboardKey.delete),
  ];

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
        for (final k in _actionKeys) k: _showActions,
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([_sync, _sync.store]),
        builder: (context, _) {
          final all = _sync.items;
          // Forget selected games that are gone.
          _selected.retainAll(all.map((i) => i.key));
          final selected = all.where((i) => _selected.contains(i.key)).toList();
          return Scaffold(
            appBar: AppBar(
              leading: const ExcludeFocus(child: BackButton()),
              title: const Text('All trailers'),
            ),
            body: _body(context, all),
            bottomNavigationBar: selected.isEmpty ? null : _selectionBar(context, selected),
          );
        },
      ),
    );
  }

  Widget _selectionBar(BuildContext context, List<OfflineItem> selected) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.secondaryContainer,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${_games(selected.length)} selected  ·  Ⓨ or Delete key for actions',
                  style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final (icon, label, run) in _actions(selected))
                    FilledButton.tonalIcon(icon: Icon(icon), label: Text(label), onPressed: run),
                  IconButton(
                    tooltip: 'Clear selection',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_selected.clear),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, List<OfflineItem> all) {
    final theme = Theme.of(context);
    final query = _query.trim().toLowerCase();
    bool shown(OfflineItem i) =>
        _matches(_filter, i) && (query.isEmpty || i.title.toLowerCase().contains(query));

    // Platforms, biggest first; games A–Z inside each.
    final groups = <String, List<OfflineItem>>{};
    for (final i in all) {
      groups.putIfAbsent(i.system.isEmpty ? 'Other' : i.system, () => []).add(i);
    }
    final names = groups.keys.toList()
      ..sort((a, b) {
        final c = groups[b]!.length.compareTo(groups[a]!.length);
        return c != 0 ? c : a.toLowerCase().compareTo(b.toLowerCase());
      });

    // One flat, lazily built list: platform headers, and the games of the
    // open ones (thousands of games stay fast). While searching, every
    // platform with a match is open.
    final rows = <Widget Function()>[];
    for (final name in names) {
      final games = groups[name]!;
      final matching = games.where(shown).toList()
        ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      if (matching.isEmpty) continue;
      final open = query.isNotEmpty || _open.contains(name);
      rows.add(
        () => _GroupHeader(
          name: name,
          games: games,
          matching: query.isEmpty ? null : matching.length,
          open: open,
          onTap: query.isNotEmpty
              ? null
              : () => setState(() => open ? _open.remove(name) : _open.add(name)),
        ),
      );
      if (open) {
        for (final i in matching) {
          rows.add(
            () => _GameRow(
              item: i,
              offlineOff: _sync.mode == OfflineMode.off,
              selected: _selected.contains(i.key),
              onToggle: () => _toggle(i.key),
              onRetry: () => _retry([i]),
              onActions: () => _showActions(i),
            ),
          );
        }
      }
    }

    int count(_Filter f) => all.where((i) => _matches(f, i)).length;
    final failed = count(_Filter.failed);
    final header = <Widget>[
      _Summary(
        sync: _sync,
        onDownloadNow: widget.onDownloadNow,
        onRetryFailed: failed == 0
            ? null
            : () {
                final n = _sync.retryFailed();
                _toast('Trying ${_games(n)} again.');
              },
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _search,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: 'Search games',
          border: const OutlineInputBorder(),
          isDense: true,
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() {
                    _search.clear();
                    _query = '';
                  }),
                ),
        ),
        onChanged: (v) => setState(() => _query = v),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final f in _Filter.values)
              if (f == _Filter.all || count(f) > 0 || _filter == f)
                ChoiceChip(
                  label: Text('${f.label} (${_n(f == _Filter.all ? all.length : count(f))})'),
                  selected: _filter == f,
                  onSelected: (_) => setState(() => _filter = f),
                ),
          ],
        ),
      ),
      if (_filter == _Filter.failed && failed > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              icon: const Icon(Icons.refresh),
              label: Text('Retry all failed (${_n(failed)})'),
              onPressed: () =>
                  _retry(all.where((i) => i.state == OfflineItemState.failed).toList()),
            ),
          ),
        ),
      if (rows.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            'Ⓐ / click selects a game. Ⓨ, Delete or right-click: delete its trailer, hide it, '
            'or retry.',
            style: theme.textTheme.bodySmall,
          ),
        ),
    ];

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      itemCount: header.length + (rows.isEmpty ? 1 : rows.length),
      itemBuilder: (context, index) {
        if (index < header.length) return header[index];
        if (rows.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              all.isEmpty
                  ? 'No games yet. Press "${_sync.mode == OfflineMode.off ? 'Find games' : 'Download now'}" '
                        'above, or start the trailers: games show up here as they\'re found.'
                  : query.isNotEmpty
                  ? 'No games match "$_query".'
                  : 'No games here.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          );
        }
        return rows[index - header.length]();
      },
    );
  }
}

/// Progress bar, what's downloading now, and Download now / Stop / Retry.
class _Summary extends StatelessWidget {
  final OfflineSync sync;
  final VoidCallback? onDownloadNow;
  final VoidCallback? onRetryFailed;

  const _Summary({required this.sync, required this.onDownloadNow, required this.onRetryFailed});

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
    final off = sync.mode == OfflineMode.off;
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
            if (off) ...[
              const SizedBox(height: 4),
              Text(
                'Offline mode is off, so nothing downloads. You can still find, hide and '
                'delete trailers here.',
                style: theme.textTheme.bodySmall,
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
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                if (sync.busy)
                  OutlinedButton.icon(
                    autofocus: true,
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                    onPressed: sync.stop,
                  )
                else
                  FilledButton.tonalIcon(
                    autofocus: true,
                    icon: Icon(off ? Icons.search : Icons.download),
                    label: Text(off ? 'Find games' : 'Download now'),
                    onPressed: onDownloadNow,
                  ),
                if (onRetryFailed != null)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.refresh),
                    label: Text('Retry failed (${_n(p.failed)})'),
                    onPressed: onRetryFailed,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "Steam · 120 of 300 downloaded · 3 failed", opens and closes its games.
class _GroupHeader extends StatefulWidget {
  final String name;
  final List<OfflineItem> games;

  /// While searching: how many games match.
  final int? matching;
  final bool open;
  final VoidCallback? onTap;

  const _GroupHeader({
    required this.name,
    required this.games,
    required this.matching,
    required this.open,
    required this.onTap,
  });

  @override
  State<_GroupHeader> createState() => _GroupHeaderState();
}

class _GroupHeaderState extends State<_GroupHeader> {
  /// For LB/RB: jump between platforms (controller_navigation.dart).
  final _focus = FocusNode(debugLabel: 'platform group');

  @override
  void initState() {
    super.initState();
    MenuSections.headers.add(_focus);
  }

  @override
  void dispose() {
    MenuSections.headers.remove(_focus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wanted = widget.games.where((i) => !_OfflineScreenState._notDownloading(i)).toList();
    final saved = widget.games.where((i) => i.state == OfflineItemState.saved).length;
    final failed = widget.games.where((i) => i.state == OfflineItemState.failed).length;
    final hidden = widget.games.where((i) => i.hidden).length;
    final total = wanted.isEmpty ? widget.games.length : wanted.length;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          focusNode: _focus,
          onTap: widget.onTap ?? () {},
          leading: Icon(widget.open ? Icons.expand_more : Icons.chevron_right),
          title: Text(widget.name, style: theme.textTheme.titleMedium),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  if (widget.matching != null) '${_n(widget.matching!)} matching',
                  '${_n(saved)} of ${_n(total)} downloaded',
                  if (failed > 0) '${_n(failed)} failed',
                  if (hidden > 0) '${_n(hidden)} hidden',
                ].join(' · '),
              ),
              const SizedBox(height: 4),
              LinearProgressIndicator(value: total == 0 ? 0 : (saved / total).clamp(0, 1)),
            ],
          ),
        ),
      ),
    );
  }
}

class _GameRow extends StatelessWidget {
  final OfflineItem item;

  /// Offline mode is off (explains why nothing downloads).
  final bool offlineOff;
  final bool selected;
  final VoidCallback onToggle;
  final VoidCallback onRetry;
  final VoidCallback onActions;

  const _GameRow({
    required this.item,
    required this.offlineOff,
    required this.selected,
    required this.onToggle,
    required this.onRetry,
    required this.onActions,
  });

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
        Icon(Icons.remove_circle_outline, color: theme.disabledColor),
        'Not downloading: you deleted its trailer',
      ),
      OfflineItemState.notSaving => (
        Icon(Icons.remove_circle_outline, color: theme.disabledColor),
        item.hidden
            ? 'Not downloading'
            : offlineOff
            ? 'Offline mode is off'
            : 'Not a favorite (offline mode saves favorites only)',
      ),
    };
    final tags = [if (item.hidden) 'Hidden: never plays'];
    return GestureDetector(
      onSecondaryTap: onActions,
      child: CallbackShortcuts(
        bindings: {for (final k in _OfflineScreenState._actionKeys) k: onActions},
        child: ListTile(
          dense: true,
          selected: selected,
          contentPadding: const EdgeInsets.only(left: 16, right: 8),
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The row itself takes focus and Ⓐ / Enter / click.
              ExcludeFocus(
                child: Checkbox(value: selected, onChanged: (_) => onToggle()),
              ),
              const SizedBox(width: 4),
              icon,
            ],
          ),
          title: Text(
            item.title,
            style: item.hidden ? TextStyle(color: theme.disabledColor) : null,
          ),
          subtitle: Text([status, ...tags].join(' · ')),
          trailing: item.state == OfflineItemState.failed
              ? TextButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                  onPressed: onRetry,
                )
              : null,
          onTap: onToggle,
        ),
      ),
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
