import 'package:material_ui/material_ui.dart';

import '../../services/catalog.dart';
import '../../services/favorites_store.dart';
import '../../services/offline_store.dart';
import '../../services/offline_sync.dart';
import '../shell/menu_shell.dart';

/// "See all trailers" (build 74, the user's chosen concept): big platform
/// tiles with how many trailers are saved, then a platform's games as big
/// rows with their state. Ⓐ on a game opens its choices (Delete trailer,
/// Don't play, Star); Ⓧ ticks games and Ⓨ opens the same choices for all
/// ticked ones. "Delete trailer" (removes the file, won't download again)
/// and "Don't play" (never shown) stay separate on purpose.
MenuPage offlinePage({
  required MenuShellController shell,
  required OfflineSync sync,

  /// Null when offline mode is off.
  required VoidCallback? onDownloadNow,
  required VoidCallback onDeleteAll,
}) {
  final listen = Listenable.merge([sync, sync.store, sync.hidden, sync.favorites]);

  void openGames(String title, bool Function(OfflineItem) which, {String? empty}) =>
      shell.push(_gamesPage(shell, sync, listen, title, which, empty: empty));

  void search() => shell.push(
    keyboardPage(
      shell: shell,
      title: 'Search games',
      value: '',
      onDone: (q) {
        final query = q.trim().toLowerCase();
        if (query.isEmpty) return;
        openGames(
          'Search: ${q.trim()}',
          (i) => i.title.toLowerCase().contains(query) || i.system.toLowerCase().contains(query),
          empty: 'No game matches "${q.trim()}".',
        );
      },
    ),
  );

  void downloadOrStop() {
    if (sync.busy) {
      sync.stop();
    } else {
      onDownloadNow?.call();
    }
  }

  return MenuPage(
    title: 'See all trailers',
    listenable: listen,
    text: () => _summary(sync),
    keys: () => {
      MenuKey.x: MenuAction(sync.busy ? 'Stop downloading' : 'Download now', downloadOrStop),
      MenuKey.y: MenuAction('Search', search),
    },
    items: () {
      final all = sync.items;
      final groups = <String, List<OfflineItem>>{};
      for (final i in all) {
        groups.putIfAbsent(i.system, () => []).add(i);
      }
      // Platforms, biggest first.
      final names = groups.keys.toList()
        ..sort((a, b) {
          final c = groups[b]!.length.compareTo(groups[a]!.length);
          return c != 0 ? c : a.toLowerCase().compareTo(b.toLowerCase());
        });
      final failed = all.where((i) => i.state == OfflineItemState.failed).length;
      final hidden = all.where(_isHidden).length;
      return [
        if (sync.busy)
          MenuItem(
            'Stop downloading',
            detail: sync.current == null ? 'Looking for trailers…' : 'Downloading…',
            icon: Icons.stop_rounded,
            iconColor: Colors.teal,
            cells: 1,
            onSelect: sync.stop,
          )
        else
          MenuItem(
            'Download now',
            detail: onDownloadNow == null ? 'Turn on "Save trailers" first' : 'Save the rest',
            icon: Icons.download_rounded,
            iconColor: Colors.teal,
            enabled: onDownloadNow != null,
            cells: 1,
            onSelect: onDownloadNow,
          ),
        MenuItem(
          'Search',
          detail: 'Find a game',
          icon: Icons.search_rounded,
          iconColor: Colors.lightBlue,
          cells: 1,
          onSelect: search,
        ),
        for (final name in names)
          MenuItem(
            name,
            detail:
                '${_n(groups[name]!.where((i) => i.state == OfflineItemState.saved).length)} '
                'of ${_n(groups[name]!.length)} saved',
            icon: _platformIcon(name),
            iconColor: _platformColor(name),
            cells: 1,
            onSelect: () => openGames(name, (i) => i.system == name),
          ),
        if (failed > 0)
          MenuItem(
            'Can\'t save',
            detail: '${_n(failed)} game${failed == 1 ? '' : 's'} · see why',
            icon: Icons.error_outline_rounded,
            iconColor: Colors.redAccent,
            cells: 1,
            onSelect: () => openGames('Can\'t save', (i) => i.state == OfflineItemState.failed),
          ),
        if (hidden > 0)
          MenuItem(
            'Hidden',
            detail: '${_n(hidden)} game${hidden == 1 ? '' : 's'} hidden or deleted',
            icon: Icons.visibility_off_rounded,
            iconColor: Colors.orange,
            cells: 1,
            onSelect: () => openGames('Hidden', _isHidden),
          ),
        if (sync.store.count > 0)
          MenuItem(
            'Delete all',
            detail: '${formatBytes(sync.store.totalBytes)} saved',
            icon: Icons.delete_outline_rounded,
            iconColor: Colors.grey,
            cells: 1,
            onSelect: onDeleteAll,
          ),
      ];
    },
  );
}

/// Games marked "Don't play" or whose trailer was deleted (Settings →
/// Games → Hidden games): Ⓐ on one brings it back.
MenuPage hiddenGamesPage({required MenuShellController shell, required OfflineSync sync}) =>
    _gamesPage(
      shell,
      sync,
      Listenable.merge([sync, sync.store, sync.hidden, sync.favorites]),
      'Hidden games',
      _isHidden,
      empty:
          'No hidden games. Choose "Don\'t play" on a game (here or during its trailer) to '
          'keep it out of the shuffle.',
    );

bool _isHidden(OfflineItem i) => i.hidden || i.state == OfflineItemState.deleted;

String _summary(OfflineSync sync) {
  final p = sync.progress;
  final left = p.total - p.saved - p.failed;
  final lines = <String>[
    p.total == 0
        ? 'Saved on this device: ${_n(sync.store.count)}'
        : 'Trailers downloaded: ${_n(p.saved)} of ${_n(p.total)}'
              '${left > 0 ? ' · ${_n(left)} to go' : ' · all done'}'
              '${sync.current != null ? ' · Saving ${sync.current}…' : ''}',
  ];
  final scanning = sync.scanning;
  if (scanning != null &&
      (scanning.status == CatalogStatus.findingTrailers ||
          scanning.status == CatalogStatus.loadingLibrary)) {
    lines.add(
      'Still checking your library (${_n(scanning.checkedGames)} of '
      '${_n(scanning.totalGames)} games), so the total may grow.',
    );
  }
  if (sync.full) lines.add('Storage limit reached: new trailers aren\'t being saved.');
  return lines.join('\n');
}

/// One row per game, A–Z; long lists only build what's on screen.
MenuPage _gamesPage(
  MenuShellController shell,
  OfflineSync sync,
  Listenable listen,
  String title,
  bool Function(OfflineItem) which, {
  String? empty,
}) {
  final ticked = <String>{};
  late final MenuPage page;
  var cached = <OfflineItem>[];

  List<OfflineItem> games() {
    cached = sync.items.where(which).toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return cached;
  }

  OfflineItem? current() =>
      page.selected >= 0 && page.selected < cached.length ? cached[page.selected] : null;

  void tick() {
    final g = current();
    if (g == null) return;
    if (!ticked.remove(g.key)) ticked.add(g.key);
    shell.refresh();
  }

  void chooseTicked() {
    final chosen = cached.where((i) => ticked.contains(i.key)).toList();
    if (chosen.isEmpty) return;
    shell.push(_choicesPage(shell, sync, listen, chosen, onDone: ticked.clear));
  }

  page = MenuPage(
    title: title,
    listenable: listen,
    rowExtent: 86,
    text: () {
      if (cached.isEmpty) return empty ?? 'Nothing here.';
      final saved = cached.where((i) => i.state == OfflineItemState.saved).length;
      return '${_n(saved)} of ${_n(cached.length)} saved'
          '${ticked.isEmpty ? ' · Ⓧ ticks games to change several at once' : ''}';
    },
    onBack: () {
      // Ⓑ first lets go of ticked games.
      if (ticked.isNotEmpty) {
        ticked.clear();
        shell.refresh();
      } else {
        shell.pop();
      }
    },
    keys: () => {
      if (cached.isNotEmpty)
        MenuKey.x: MenuAction(
          current() != null && ticked.contains(current()!.key) ? 'Untick' : 'Tick',
          tick,
        ),
      if (ticked.isNotEmpty)
        MenuKey.y: MenuAction('${_n(ticked.length)} ticked: choose', chooseTicked),
    },
    items: () => [
      for (final g in games())
        MenuItem(
          g.title,
          detail: _stateText(sync, g),
          detailLines: 1,
          icon: ticked.contains(g.key) ? Icons.check_box_rounded : _stateIcon(g),
          iconColor: ticked.contains(g.key) ? Colors.white : _stateColor(g),
          leading: _GamePicture(
            appId: g.steamAppId,
            badge: ticked.contains(g.key) ? Icons.check_box_rounded : _stateIcon(g),
            badgeColor: ticked.contains(g.key) ? Colors.white : _stateColor(g),
          ),
          value: ticked.contains(g.key) ? 'Ticked' : null,
          onSelect: () => shell.push(
            _choicesPage(
              shell,
              sync,
              listen,
              [g],
              ticked: ticked.contains(g.key),
              onTick: () {
                if (!ticked.remove(g.key)) ticked.add(g.key);
              },
            ),
          ),
        ),
    ],
  );
  return page;
}

/// What can be done with one game, or with all ticked games.
MenuPage _choicesPage(
  MenuShellController shell,
  OfflineSync sync,
  Listenable listen,
  List<OfflineItem> chosen, {
  VoidCallback? onDone,
  bool ticked = false,
  VoidCallback? onTick,
}) {
  final one = chosen.length == 1 ? chosen.first : null;
  final keys = {for (final i in chosen) i.key};

  Future<void> finish(Future<void> Function() action) async {
    shell.pop();
    await action();
    onDone?.call();
    shell.refresh();
  }

  void delete() {
    final n = chosen.length;
    shell.push(
      confirmPage(
        shell: shell,
        title: 'Delete ${one != null ? 'this trailer' : '$n trailers'}?',
        text:
            'The saved video is removed from this device and won\'t download again. '
            'The game can still play by streaming unless you also choose "Don\'t play".',
        yes: 'Delete',
        onYes: () => finish(() => sync.deleteGames(keys)),
      ),
    );
  }

  return MenuPage(
    title: one?.title ?? '${_n(chosen.length)} games ticked',
    listenable: listen,
    header: one?.steamAppId == null
        ? null
        : (context) => Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _GamePicture(appId: one!.steamAppId, width: 276, height: 129),
            ),
          ),
    text: () => one != null
        ? '${one.system} · ${_stateText(sync, one)}'
        : chosen.map((i) => i.title).take(6).join(', ') + (chosen.length > 6 ? '…' : ''),
    items: () {
      final anyDeleted = chosen.any((i) => i.state == OfflineItemState.deleted);
      final anyToDelete = chosen.any((i) => i.state != OfflineItemState.deleted);
      final allHidden = chosen.every((i) => sync.hidden.contains(i.key));
      final starred = one != null && sync.favorites.contains(one.key);
      return [
        if (anyToDelete)
          MenuItem(
            'Delete trailer',
            detail: 'Won\'t download again',
            icon: Icons.delete_outline_rounded,
            iconColor: Colors.redAccent,
            cells: 1,
            onSelect: delete,
          ),
        if (anyDeleted)
          MenuItem(
            'Download again',
            detail: 'Undo "Delete trailer"',
            icon: Icons.restore_rounded,
            iconColor: Colors.teal,
            cells: 1,
            onSelect: () => finish(() => sync.allowAgain(keys)),
          ),
        MenuItem(
          allHidden ? 'Play again' : 'Don\'t play',
          detail: allHidden ? 'Back in the shuffle' : 'Keep it out of the shuffle',
          icon: allHidden ? Icons.visibility_rounded : Icons.visibility_off_rounded,
          iconColor: Colors.orange,
          cells: 1,
          onSelect: () => finish(() => sync.setHidden(chosen, !allHidden)),
        ),
        if (one != null)
          MenuItem(
            starred ? 'Unstar' : 'Star',
            detail: starred ? 'Remove from favorites' : 'Add to favorites',
            icon: starred ? Icons.star_outline_rounded : Icons.star_rounded,
            iconColor: Colors.amber,
            cells: 1,
            onSelect: () => finish(() async {
              if (starred) {
                await sync.favorites.remove(one.key);
              } else {
                await sync.favorites.addAll([
                  Favorite(
                    key: one.key,
                    title: one.title,
                    system: one.system,
                    addedAt: DateTime.now(),
                  ),
                ]);
              }
            }),
          ),
        if (onTick != null)
          MenuItem(
            ticked ? 'Untick' : 'Tick',
            detail: 'Change several at once',
            icon: ticked ? Icons.check_box_outline_blank_rounded : Icons.check_box_rounded,
            iconColor: Colors.lightBlue,
            cells: 1,
            onSelect: () {
              onTick();
              shell.pop();
            },
          ),
        MenuItem(
          'Cancel',
          icon: Icons.close_rounded,
          iconColor: Colors.grey,
          cells: 1,
          onSelect: shell.pop,
        ),
      ];
    },
  );
}

/// The game's picture from Steam (its store header), with its state as a
/// small badge in the corner. Without a picture: just the state icon.
class _GamePicture extends StatelessWidget {
  final String? appId;
  final IconData? badge;
  final Color? badgeColor;
  final double width, height;

  const _GamePicture({
    required this.appId,
    this.badge,
    this.badgeColor,
    this.width = 112,
    this.height = 52,
  });

  @override
  Widget build(BuildContext context) {
    final id = appId;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    Widget fallback() => Container(
      color: Colors.white10,
      alignment: Alignment.center,
      // With a corner badge, the middle shows a plain controller (no twin icons).
      child: id != null && badge != null
          ? const Icon(Icons.sports_esports_rounded, size: 28, color: Colors.white24)
          : Icon(badge ?? Icons.sports_esports_rounded, size: 30, color: badgeColor),
    );
    final picture = id == null || int.tryParse(id) == null
        ? fallback()
        : Image.network(
            'https://cdn.cloudflare.steamstatic.com/steam/apps/$id/header.jpg',
            fit: BoxFit.cover,
            cacheWidth: (width * ratio).round(),
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallback(),
            frameBuilder: (_, child, frame, sync) =>
                frame == null && !sync ? Container(color: Colors.white10) : child,
          );
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: ClipRRect(borderRadius: BorderRadius.circular(6), child: picture),
          ),
          if (badge != null && id != null)
            Positioned(
              right: -6,
              bottom: -6,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(color: Color(0xFF14161C), shape: BoxShape.circle),
                child: Icon(badge, size: 22, color: badgeColor),
              ),
            ),
        ],
      ),
    );
  }
}

String _stateText(OfflineSync sync, OfflineItem g) {
  final text = switch (g.state) {
    OfflineItemState.saved => () {
      final t = sync.store[g.key];
      return t == null ? 'Saved' : 'Saved · ${formatBytes(t.bytes)}';
    }(),
    OfflineItemState.downloading => 'Downloading…',
    OfflineItemState.queued => 'Waiting',
    OfflineItemState.failed => 'Can\'t save${g.reason == null ? '' : ': ${g.reason}'}',
    OfflineItemState.deleted => 'Deleted: won\'t download again',
    _ => 'Not saved yet',
  };
  return g.hidden ? 'Hidden: not played · $text' : text;
}

IconData _stateIcon(OfflineItem g) {
  if (g.hidden) return Icons.visibility_off_rounded;
  return switch (g.state) {
    OfflineItemState.saved => Icons.check_circle_rounded,
    OfflineItemState.downloading => Icons.downloading_rounded,
    OfflineItemState.queued => Icons.schedule_rounded,
    OfflineItemState.failed => Icons.error_outline_rounded,
    OfflineItemState.deleted => Icons.delete_outline_rounded,
    _ => Icons.radio_button_unchecked_rounded,
  };
}

Color _stateColor(OfflineItem g) {
  if (g.hidden) return Colors.orange;
  return switch (g.state) {
    OfflineItemState.saved => Colors.green,
    OfflineItemState.downloading => Colors.lightBlue,
    OfflineItemState.failed => Colors.redAccent,
    _ => Colors.grey,
  };
}

IconData _platformIcon(String name) {
  final n = name.toLowerCase();
  if (n.contains('playstation') || n.contains('ps')) return Icons.videogame_asset_rounded;
  return Icons.sports_esports_rounded;
}

Color _platformColor(String name) {
  final n = name.toLowerCase();
  if (n.contains('steam')) return Colors.blue;
  if (n.contains('playstation')) return Colors.indigoAccent;
  if (n.contains('xbox')) return Colors.green;
  if (n.contains('epic')) return Colors.blueGrey;
  if (n.contains('gog')) return Colors.purpleAccent;
  if (n.contains('ubisoft')) return Colors.cyan;
  if (n.contains('ea')) return Colors.deepOrange;
  if (n.contains('battle')) return Colors.lightBlueAccent;
  if (n.contains('amazon')) return Colors.amber;
  const others = [Colors.pinkAccent, Colors.tealAccent, Colors.lime, Colors.deepPurpleAccent];
  return others[name.codeUnits.fold(0, (a, b) => a + b) % others.length];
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
