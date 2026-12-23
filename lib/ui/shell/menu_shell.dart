import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform/controller.dart';
import '../../services/menu_input.dart';

/// Menus built the way App Shortcuts does them, because that works
/// reliably with a controller in Xbox mode: every page is a list (or grid)
/// of items, and the page itself keeps track of which item is selected.
/// Flutter's own focus system isn't used for moving around at all, so
/// nothing can "lose" the selection. The same pages work with a keyboard
/// and by touch (tap an item, tap a button hint at the bottom, drag to
/// scroll).

/// What a controller, a keyboard or a tap on the bottom bar can ask for.
enum MenuKey { up, down, left, right, select, back, x, y, start, pageUp, pageDown }

/// A labelled action for one of the buttons shown at the bottom.
class MenuAction {
  final String label;
  final VoidCallback run;
  const MenuAction(this.label, this.run);
}

class MenuItem {
  final String title;
  final String detail;
  final int detailLines;

  /// Shown on the right: the current choice, e.g. "10 GB".
  final String? value;

  /// Draws an on/off switch on the right.
  final bool? toggle;
  final IconData? icon;
  final Color? iconColor;

  /// Stands out (the main action of a page, the update banner).
  final bool accent;

  /// Selectable, but greyed out and does nothing.
  final bool enabled;

  /// 0: a row of its own. Otherwise how many grid columns it takes.
  final int cells;
  final VoidCallback? onSelect;

  /// Left/right (−1 / +1) on this item, e.g. to change a choice.
  final void Function(int step)? onAdjust;

  /// Extra content under the text (progress bars, live status).
  final Widget? below;

  /// Drawn instead of the icon on rows (e.g. a game's picture).
  final Widget? leading;

  const MenuItem(
    this.title, {
    this.detail = '',
    this.detailLines = 3,
    this.value,
    this.toggle,
    this.icon,
    this.iconColor,
    this.accent = false,
    this.enabled = true,
    this.cells = 0,
    this.onSelect,
    this.onAdjust,
    this.below,
    this.leading,
  });

  /// Text only: nothing happens when it is chosen.
  bool get isInfo => onSelect == null && onAdjust == null;
}

/// One screen: some text, then rows or tiles, then what the buttons do.
/// Items are asked for again every time the page is drawn, so they always
/// show the current state.
class MenuPage {
  final String title;
  final List<MenuItem> Function() items;
  final String Function()? text;

  /// Text under the items (e.g. a log).
  final String Function()? footerText;

  /// Extra button actions, by button. Select and Back have defaults.
  final Map<MenuKey, MenuAction> Function()? keys;

  /// Instead of closing the page.
  final VoidCallback? onBack;

  /// Grid pages (the on-screen keyboard): columns per row.
  final int columns;

  /// Redraw when this changes.
  final Listenable? listenable;

  /// Lets the page handle a key first. True if it did.
  final bool Function(MenuKey key)? onKey;

  /// A character from a real keyboard ('\b' = backspace). True if used.
  final bool Function(String char)? onType;

  /// Drawn above the items (e.g. the text being typed).
  final Widget Function(BuildContext context)? header;

  MenuPage({
    required this.title,
    required this.items,
    this.text,
    this.footerText,
    this.keys,
    this.onBack,
    this.columns = 0,
    this.listenable,
    this.onKey,
    this.onType,
    this.header,
    this.selected = 0,
    this.rowExtent,
  });

  /// Long lists (thousands of games): every row is this tall (with its
  /// gap), and only the rows on screen are built.
  final double? rowExtent;

  int selected;
  final scroll = ScrollController();

  /// Big-tile pages (columns 0): how many tiles fit across, as last drawn.
  int fitColumns = 1;

  /// Columns used for moving around the grid.
  int get gridColumns => columns > 0 ? columns : fitColumns;
}

/// The stack of pages. Pages push and pop through this.
class MenuShellController extends ChangeNotifier {
  final List<MenuPage> _pages = [];
  List<MenuPage> get pages => List.unmodifiable(_pages);
  MenuPage get top => _pages.last;

  void push(MenuPage page) {
    _pages.add(page);
    notifyListeners();
  }

  void pop() {
    if (_pages.length <= 1) return;
    _pages.removeLast();
    notifyListeners();
  }

  /// Closes pages above [page].
  void popTo(MenuPage page) {
    while (_pages.length > 1 && _pages.last != page) {
      _pages.removeLast();
    }
    notifyListeners();
  }

  /// Something the items show has changed.
  void refresh() => notifyListeners();
}

class MenuShell extends StatefulWidget {
  final MenuShellController controller;

  /// Start (☰) on pages that don't use it themselves.
  final VoidCallback? onStart;

  /// Small text in the top-right corner (e.g. the version).
  final String corner;

  /// Where controller commands come from; the real controller unless a
  /// test says otherwise.
  final Stream<MenuCommand>? commands;

  const MenuShell({
    super.key,
    required this.controller,
    this.onStart,
    this.corner = '',
    this.commands,
  });

  @override
  State<MenuShell> createState() => MenuShellState();
}

class MenuShellState extends State<MenuShell> {
  StreamSubscription<MenuCommand>? _sub;
  final _focus = FocusNode(debugLabel: 'menu');
  final _clock = Stopwatch()..start();
  Listenable? _pageListenable;
  List<GlobalKey> _itemKeys = [];
  MenuPage? _shown;

  /// When each key last arrived from the controller / the keyboard: one
  /// press can arrive both ways (Steam Input, Xbox mode).
  final _fromPad = <MenuKey, Duration>{};
  final _fromKeys = <MenuKey, Duration>{};
  static const _sameInput = Duration(milliseconds: 350);

  MenuPage get _top => widget.controller.top;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _watchPage();
    _sub = (widget.commands ?? ControllerInput.menu()).listen(_onPad);
    // Keys are taken before any focus handling, so nothing can "lose" them.
    HardwareKeyboard.instance.addHandler(_onAnyKey);
  }

  bool _onAnyKey(KeyEvent e) {
    if (!_active) return false;
    return _onKey(_focus, e) == KeyEventResult.handled;
  }

  @override
  void dispose() {
    _sub?.cancel();
    HardwareKeyboard.instance.removeHandler(_onAnyKey);
    widget.controller.removeListener(_changed);
    _pageListenable?.removeListener(_redraw);
    _focus.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _changed() {
    _watchPage();
    _redraw();
    // A new page: show its selected item.
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(null));
  }

  void _watchPage() {
    final l = widget.controller._pages.isEmpty ? null : _top.listenable;
    if (l == _pageListenable) return;
    _pageListenable?.removeListener(_redraw);
    _pageListenable = l?..addListener(_redraw);
  }

  /// Only while this screen is in front (not under a pushed route).
  bool get _active => mounted && (ModalRoute.of(context)?.isCurrent ?? true);

  void _onPad(MenuCommand c) {
    if (!_active) return;
    final key = switch (c) {
      MenuCommand.up => MenuKey.up,
      MenuCommand.down => MenuKey.down,
      MenuCommand.left => MenuKey.left,
      MenuCommand.right => MenuKey.right,
      MenuCommand.activate => MenuKey.select,
      MenuCommand.back => MenuKey.back,
      MenuCommand.x => MenuKey.x,
      MenuCommand.y => MenuKey.y,
      MenuCommand.start => MenuKey.start,
      MenuCommand.previousSection => MenuKey.pageUp,
      MenuCommand.nextSection => MenuKey.pageDown,
    };
    final now = _clock.elapsed;
    final typed = _fromKeys[key];
    if (typed != null && now - typed < _sameInput) return;
    _fromPad[key] = now;
    press(key);
  }

  static MenuKey? _keyFor(LogicalKeyboardKey k) {
    if (k == LogicalKeyboardKey.arrowUp) return MenuKey.up;
    if (k == LogicalKeyboardKey.arrowDown) return MenuKey.down;
    if (k == LogicalKeyboardKey.arrowLeft) return MenuKey.left;
    if (k == LogicalKeyboardKey.arrowRight) return MenuKey.right;
    if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.gameButtonA ||
        k == LogicalKeyboardKey.select) {
      return MenuKey.select;
    }
    if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.gameButtonB ||
        k == LogicalKeyboardKey.goBack ||
        k == LogicalKeyboardKey.browserBack) {
      return MenuKey.back;
    }
    if (k == LogicalKeyboardKey.gameButtonX) return MenuKey.x;
    if (k == LogicalKeyboardKey.gameButtonY) return MenuKey.y;
    if (k == LogicalKeyboardKey.gameButtonStart) return MenuKey.start;
    if (k == LogicalKeyboardKey.pageUp || k == LogicalKeyboardKey.gameButtonLeft1) {
      return MenuKey.pageUp;
    }
    if (k == LogicalKeyboardKey.pageDown || k == LogicalKeyboardKey.gameButtonRight1) {
      return MenuKey.pageDown;
    }
    return null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final page = _top;
    final key = _keyFor(e.logicalKey);
    // Typing on a real keyboard into the on-screen keyboard page.
    final type = page.onType;
    if (type != null && !(key != null && key.index <= MenuKey.select.index)) {
      if (e.logicalKey == LogicalKeyboardKey.backspace) {
        if (type('\b')) _redraw();
        return KeyEventResult.handled;
      }
      final c = e.character;
      if (c != null && c.isNotEmpty && c.codeUnitAt(0) >= 32 && c.codeUnitAt(0) != 127) {
        if (type(c)) _redraw();
        return KeyEventResult.handled;
      }
    }
    if (key == null) {
      if (e.logicalKey == LogicalKeyboardKey.space) {
        if (e is KeyDownEvent) press(MenuKey.select);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // Held keys repeat only for moving around.
    if (e is KeyRepeatEvent && key.index > MenuKey.right.index) return KeyEventResult.handled;
    final now = _clock.elapsed;
    final pad = _fromPad[key];
    if (pad != null && now - pad < _sameInput) return KeyEventResult.handled;
    _fromKeys[key] = now;
    press(key);
    return KeyEventResult.handled;
  }

  /// Does what [key] means on the page in front.
  void press(MenuKey key) {
    final page = _top;
    if (page.onKey?.call(key) ?? false) {
      _redraw();
      return;
    }
    final action = page.keys?.call()[key];
    final items = page.items();
    final current = page.selected >= 0 && page.selected < items.length
        ? items[page.selected]
        : null;
    if (action != null) {
      action.run();
    } else if (key == MenuKey.back) {
      if (page.onBack != null) {
        page.onBack!();
      } else {
        widget.controller.pop();
      }
      return;
    } else if (key == MenuKey.start) {
      widget.onStart?.call();
    } else if (key == MenuKey.select) {
      if (current != null && current.enabled) {
        if (current.onSelect != null) {
          current.onSelect!();
        } else {
          current.onAdjust?.call(1);
        }
      }
    } else if ((key == MenuKey.left || key == MenuKey.right) &&
        current != null &&
        current.cells == 0 &&
        current.onAdjust != null) {
      if (current.enabled) current.onAdjust!(key == MenuKey.right ? 1 : -1);
    } else if (key == MenuKey.pageUp || key == MenuKey.pageDown) {
      _move(page, items, key == MenuKey.pageDown ? MenuKey.down : MenuKey.up, steps: 6);
    } else if (key.index <= MenuKey.right.index) {
      _move(page, items, key);
    }
    if (_top == page) _redraw();
  }

  /// Where each item sits on a grid: (row, first column, columns taken).
  static List<(int, int, int)> _places(MenuPage page, List<MenuItem> items) {
    final columns = page.gridColumns;
    final out = <(int, int, int)>[];
    var row = 0, column = 0;
    for (final i in items) {
      if (i.cells == 0) {
        if (column > 0) {
          row++;
          column = 0;
        }
        out.add((row, 0, columns));
        row++;
        continue;
      }
      if (column > 0 && column + i.cells > columns) {
        row++;
        column = 0;
      }
      out.add((row, column, i.cells));
      column += i.cells;
    }
    return out;
  }

  void _move(MenuPage page, List<MenuItem> items, MenuKey dir, {int steps = 1}) {
    if (items.isEmpty) {
      _scrollBy(page, dir == MenuKey.down ? 1 : -1);
      return;
    }
    for (var s = 0; s < steps; s++) {
      final next = _next(page, items, dir);
      if (next == page.selected) {
        // At the edge: show the rest of the page (text under the items).
        if (s == 0 && (dir == MenuKey.down || dir == MenuKey.up)) {
          _scrollBy(page, dir == MenuKey.down ? 1 : -1);
          return;
        }
        break;
      }
      page.selected = next;
    }
    _redraw();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(dir));
  }

  /// The item reached by going one step in a direction.
  int _next(MenuPage page, List<MenuItem> items, MenuKey dir) {
    if (page.selected < 0 || page.selected >= items.length) return 0;
    final places = _places(page, items);
    final (fromRow, fromCol, fromSpan) = places[page.selected];
    var best = page.selected;
    var bestScore = 1 << 62;
    for (var i = 0; i < items.length; i++) {
      final (row, col, span) = places[i];
      int along, across;
      if (dir == MenuKey.left || dir == MenuKey.right) {
        if (row != fromRow) continue;
        along = dir == MenuKey.right ? col - fromCol : fromCol - col;
        across = 0;
      } else {
        if (row == fromRow) continue;
        along = dir == MenuKey.down ? row - fromRow : fromRow - row;
        // Straight below or above wins; otherwise the closest sideways.
        final overlaps = col < fromCol + fromSpan && fromCol < col + span;
        across = overlaps ? 0 : ((col * 2 + span) - (fromCol * 2 + fromSpan)).abs();
      }
      if (along <= 0) continue;
      final score = along * 100000 + across;
      if (score < bestScore) {
        bestScore = score;
        best = i;
      }
    }
    return best;
  }

  void _scrollBy(MenuPage page, int direction) {
    if (!page.scroll.hasClients) return;
    final p = page.scroll.position;
    final target = (p.pixels + direction * p.viewportDimension * 0.7).clamp(
      p.minScrollExtent,
      p.maxScrollExtent,
    );
    p.animateTo(target, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
  }

  /// Scrolls the selected item into view.
  void _reveal(MenuKey? dir) {
    if (!mounted || widget.controller._pages.isEmpty) return;
    final page = _top;
    final extent = page.rowExtent;
    if (extent != null) {
      if (!page.scroll.hasClients) return;
      final p = page.scroll.position;
      final top = page.selected * extent;
      final bottom = top + extent + 16;
      double? to;
      if (top < p.pixels) to = top;
      if (bottom > p.pixels + p.viewportDimension) to = bottom - p.viewportDimension;
      if (to == null) return;
      to = to.clamp(p.minScrollExtent, p.maxScrollExtent);
      if ((to - p.pixels).abs() > p.viewportDimension * 2) {
        page.scroll.jumpTo(to);
      } else {
        page.scroll.animateTo(
          to,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
      }
      return;
    }
    if (page.selected == 0 && page.scroll.hasClients) {
      // The first item: also show the text above it.
      final ctx = _itemKeys.isEmpty ? null : _itemKeys.first.currentContext;
      final box = ctx?.findRenderObject() as RenderBox?;
      final viewport = page.scroll.position.viewportDimension;
      final top = box == null
          ? 0.0
          : box.localToGlobal(Offset.zero).dy + page.scroll.offset - _contentTop();
      if (box == null || top + box.size.height < viewport) {
        page.scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
        );
        return;
      }
    }
    if (page.selected >= _itemKeys.length) return;
    final ctx = _itemKeys[page.selected].currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      alignmentPolicy: dir == MenuKey.up || dir == MenuKey.left
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  double _contentTop() {
    final box = context.findRenderObject() as RenderBox?;
    return (box?.localToGlobal(Offset.zero).dy ?? 0) + _headerHeight;
  }

  static const _headerHeight = 72.0, _footerHeight = 64.0;

  void _tapItem(MenuPage page, int index, MenuItem item) {
    _focus.requestFocus();
    setState(() => page.selected = index);
    if (!item.enabled) return;
    if (item.onSelect != null) {
      item.onSelect!();
    } else {
      item.onAdjust?.call(1);
    }
    _redraw();
  }

  @override
  Widget build(BuildContext context) {
    final page = _top;
    if (_shown != page) {
      _shown = page;
      _itemKeys = [];
    }
    final items = page.items();
    if (page.selected >= items.length) page.selected = items.isEmpty ? 0 : items.length - 1;
    while (_itemKeys.length < items.length) {
      _itemKeys.add(GlobalKey());
    }
    final scheme = Theme.of(context).colorScheme;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      child: Material(
        color: scheme.surface,
        child: Column(
          children: [
            _header(page, scheme),
            Expanded(
              child: page.rowExtent != null
                  ? _lazy(page, items, scheme)
                  : _content(page, items, scheme),
            ),
            _footer(page, items, scheme),
          ],
        ),
      ),
    );
  }

  Widget _header(MenuPage page, ColorScheme scheme) {
    final canGoBack = widget.controller._pages.length > 1 || page.onBack != null;
    return SizedBox(
      height: _headerHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          children: [
            if (canGoBack) ...[
              Material(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => press(MenuKey.back),
                  child: const SizedBox(
                    width: 56,
                    height: 48,
                    child: Icon(Icons.chevron_left_rounded, size: 34),
                  ),
                ),
              ),
              const SizedBox(width: 16),
            ],
            Expanded(
              child: Text(
                page.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
              ),
            ),
            if (widget.corner.isNotEmpty)
              Text(widget.corner, style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }

  /// Big tiles: about this wide (they stretch to fill the row) and high.
  static const _tileWidth = 180.0, _tileHeight = 176.0, _gap = 12.0;

  Widget _content(MenuPage page, List<MenuItem> items, ColorScheme scheme) {
    return LayoutBuilder(
      builder: (context, box) {
        final big = page.columns == 0;
        final grid = items.any((i) => i.cells > 0);
        final maxWidth = grid ? (big ? 1400.0 : 1100.0) : 960.0;
        final inner = (box.maxWidth - 48).clamp(100.0, maxWidth);
        if (big) {
          page.fitColumns = ((inner + _gap) / (_tileWidth + _gap)).floor().clamp(1, 12);
        }
        return _scroll(page, items, scheme, inner, big);
      },
    );
  }

  /// A long list: only the rows on screen are built.
  Widget _lazy(MenuPage page, List<MenuItem> items, ColorScheme scheme) {
    final text = page.text?.call() ?? '';
    return LayoutBuilder(
      builder: (context, box) {
        final inner = (box.maxWidth - 48).clamp(100.0, 960.0);
        return Column(
          children: [
            if (text.isNotEmpty)
              SizedBox(
                width: inner,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 14),
                  child: Text(
                    text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 17, color: scheme.onSurfaceVariant, height: 1.35),
                  ),
                ),
              ),
            Expanded(
              child: ListView.builder(
                controller: page.scroll,
                padding: const EdgeInsets.only(top: 4, bottom: 16),
                itemExtent: page.rowExtent,
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return Center(
                    child: SizedBox(
                      width: inner,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _Tile(
                          item: item,
                          selected: index == page.selected,
                          onTap: () => _tapItem(page, index, item),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _scroll(MenuPage page, List<MenuItem> items, ColorScheme scheme, double inner, bool big) {
    final text = page.text?.call() ?? '';
    final footerText = page.footerText?.call() ?? '';
    final columns = page.gridColumns;
    final rows = <Widget>[];
    var gridRow = <Widget>[];
    var used = 0;
    void endGridRow() {
      if (gridRow.isEmpty) return;
      if (used < columns) gridRow.add(Spacer(flex: columns - used));
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: big ? _gap : 10),
          child: SizedBox(
            height: big ? _tileHeight : 60,
            child: Row(children: gridRow),
          ),
        ),
      );
      gridRow = [];
      used = 0;
    }

    for (final (index, item) in items.indexed) {
      final tile = _Tile(
        key: _itemKeys[index],
        item: item,
        big: big,
        selected: index == page.selected,
        onTap: () => _tapItem(page, index, item),
      );
      if (item.cells == 0) {
        endGridRow();
        rows.add(Padding(padding: const EdgeInsets.only(bottom: 12), child: tile));
      } else {
        if (used + item.cells > columns) endGridRow();
        gridRow.add(
          Expanded(
            flex: item.cells,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: big ? _gap / 2 : 5),
              child: tile,
            ),
          ),
        );
        used += item.cells;
      }
    }
    endGridRow();
    return SingleChildScrollView(
      controller: page.scroll,
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Center(
        child: SizedBox(
          width: inner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Text(
                    text,
                    style: TextStyle(fontSize: 17, color: scheme.onSurfaceVariant, height: 1.35),
                  ),
                ),
              if (page.header != null) page.header!(context),
              ...rows,
              if (footerText.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SelectableText(
                    footerText,
                    style: const TextStyle(fontFamily: 'Consolas', fontSize: 13),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static const _order = [MenuKey.select, MenuKey.back, MenuKey.x, MenuKey.y, MenuKey.start];

  Widget _footer(MenuPage page, List<MenuItem> items, ColorScheme scheme) {
    final keys = page.keys?.call() ?? const {};
    final current = page.selected < items.length ? items[page.selected] : null;
    String? labelFor(MenuKey k) {
      final a = keys[k];
      if (a != null) return a.label;
      return switch (k) {
        MenuKey.select when current != null && !current.isInfo && current.enabled =>
          current.toggle != null
              ? (current.toggle! ? 'Turn off' : 'Turn on')
              : current.onAdjust != null && current.onSelect == null
              ? 'Change'
              : 'Select',
        MenuKey.back when widget.controller._pages.length > 1 || page.onBack != null => 'Back',
        MenuKey.start when widget.onStart != null => 'Play trailers',
        _ => null,
      };
    }

    return Container(
      height: _footerHeight,
      color: scheme.surfaceContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          for (final k in _order)
            if (labelFor(k) case final label?)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: () => press(k),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        _ButtonDot(k),
                        const SizedBox(width: 8),
                        Text(label, style: const TextStyle(fontSize: 17)),
                      ],
                    ),
                  ),
                ),
              ),
          if (current?.onAdjust != null && current!.cells == 0 && current.enabled) ...[
            const Spacer(),
            Text('◀ ▶ change', style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }
}

/// The coloured circle of a controller button.
class _ButtonDot extends StatelessWidget {
  final MenuKey k;
  const _ButtonDot(this.k);

  @override
  Widget build(BuildContext context) {
    final color = switch (k) {
      MenuKey.select => const Color(0xFF4CAF50),
      MenuKey.back => const Color(0xFFE24A4A),
      MenuKey.x => const Color(0xFF428CF5),
      MenuKey.y => const Color(0xFFF2BE30),
      _ => const Color(0xFFA5ACBA),
    };
    const ink = Color(0xFF14161C);
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: k == MenuKey.start
          ? const Icon(Icons.menu, size: 18, color: ink)
          : Text(switch (k) {
              MenuKey.select => 'A',
              MenuKey.back => 'B',
              MenuKey.x => 'X',
              _ => 'Y',
            }, style: const TextStyle(color: ink, fontSize: 16, fontWeight: FontWeight.bold)),
    );
  }
}

class _Tile extends StatelessWidget {
  final MenuItem item;
  final bool selected;
  final bool big;
  final VoidCallback onTap;
  const _Tile({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
    this.big = false,
  });

  /// A big square tile with a large icon, like App Shortcuts' home screen.
  Widget _bigTile(ColorScheme scheme, Color fill, Color ink, Color dim, Border border) {
    final iconColor = item.accent ? ink : item.iconColor ?? scheme.primary;
    return Opacity(
      opacity: item.enabled ? 1 : 0.45,
      child: AnimatedScale(
        scale: selected ? 1.04 : 1,
        duration: const Duration(milliseconds: 120),
        child: Material(
          color: fill,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Container(
              decoration: BoxDecoration(border: border, borderRadius: BorderRadius.circular(14)),
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: iconColor.withValues(alpha: item.accent ? 0.18 : 0.16),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            item.icon ?? Icons.circle_outlined,
                            size: 44,
                            color: iconColor,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          item.title,
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            height: 1.15,
                            fontWeight: FontWeight.bold,
                            color: ink,
                          ),
                        ),
                        if ((item.value ?? item.detail).isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            item.value ?? item.detail,
                            maxLines: 1,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: dim),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (item.toggle != null)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: item.toggle! ? Colors.green : scheme.outline,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          item.toggle! ? 'On' : 'Off',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = item.accent
        ? scheme.primary
        : selected
        ? scheme.surfaceContainerHighest
        : scheme.surfaceContainerHigh;
    final ink = item.accent ? scheme.onPrimary : scheme.onSurface;
    final dim = item.accent ? scheme.onPrimary : scheme.onSurfaceVariant;
    final faded = !item.enabled;
    final border = selected
        ? Border.all(color: scheme.onSurface, width: 4)
        : Border.all(color: Colors.transparent, width: 4);
    if (item.cells > 0 && big) return _bigTile(scheme, fill, ink, dim, border);
    if (item.cells > 0) {
      return Material(
        color: fill,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(border: border, borderRadius: BorderRadius.circular(8)),
            alignment: Alignment.center,
            child: Text(
              item.title,
              style: TextStyle(color: ink, fontSize: item.title.length == 1 ? 24 : 17),
            ),
          ),
        ),
      );
    }
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          item.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: ink),
        ),
        if (item.detail.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            item.detail,
            maxLines: item.detailLines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 15, color: dim, height: 1.3),
          ),
        ],
        if (item.below != null) ...[const SizedBox(height: 8), item.below!],
      ],
    );
    return Opacity(
      opacity: faded ? 0.45 : 1,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 72),
            decoration: BoxDecoration(border: border, borderRadius: BorderRadius.circular(8)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                if (item.leading != null) ...[
                  item.leading!,
                  const SizedBox(width: 16),
                ] else if (item.icon != null) ...[
                  Icon(item.icon, size: 32, color: item.iconColor ?? ink),
                  const SizedBox(width: 16),
                ],
                Expanded(child: body),
                if (item.value != null) ...[
                  const SizedBox(width: 12),
                  if (item.onAdjust != null && item.enabled)
                    Icon(Icons.chevron_left_rounded, color: dim),
                  Text(
                    item.value!,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: ink),
                  ),
                  if (item.onAdjust != null && item.enabled)
                    Icon(Icons.chevron_right_rounded, color: dim),
                ],
                if (item.toggle != null) ...[
                  const SizedBox(width: 12),
                  IgnorePointer(
                    child: Switch(value: item.toggle!, onChanged: item.enabled ? (_) {} : null),
                  ),
                ],
                if (item.isInfo == false &&
                    item.value == null &&
                    item.toggle == null &&
                    item.onSelect != null)
                  Icon(Icons.chevron_right_rounded, color: dim),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Text entry that works with a controller, touch or a real keyboard.
MenuPage keyboardPage({
  required MenuShellController shell,
  required String title,
  required String value,
  required ValueChanged<String> onDone,
  bool hidden = false,
}) {
  const letters = ['1234567890', 'qwertyuiop', "asdfghjkl'", 'zxcvbnm,.-'];
  const symbols = ['1234567890', '!@#\$%^&*()', '-_=+[]{}\\|', ';:"<>/?~`@'];
  var text = value;
  var caret = text.length;
  var shift = false, symbolMode = false, typedOnKeyboard = false, show = !hidden;
  late final MenuPage page;

  void done() {
    shell.pop();
    onDone(text);
  }

  void insert(String s) {
    s = s.replaceAll('\r', '').replaceAll('\n', ' ');
    text = text.substring(0, caret) + s + text.substring(caret);
    caret += s.length;
    shift = false;
  }

  void backspace() {
    if (caret == 0) return;
    text = text.substring(0, caret - 1) + text.substring(caret);
    caret--;
  }

  List<MenuItem> items() => [
    for (final row in symbolMode ? symbols : letters)
      for (final c in row.split(''))
        MenuItem(
          shift && !symbolMode ? c.toUpperCase() : c,
          cells: 1,
          onSelect: () => insert(shift && !symbolMode ? c.toUpperCase() : c),
        ),
    MenuItem('Shift', cells: 2, accent: shift, onSelect: () => shift = !shift),
    MenuItem(symbolMode ? 'abc' : '#+=', cells: 2, onSelect: () => symbolMode = !symbolMode),
    MenuItem('Space', cells: 2, onSelect: () => insert(' ')),
    MenuItem('Delete', cells: 2, onSelect: backspace),
    MenuItem('◀', cells: 1, onSelect: () => caret = (caret - 1).clamp(0, text.length)),
    MenuItem('▶', cells: 1, onSelect: () => caret = (caret + 1).clamp(0, text.length)),
    MenuItem(
      'Paste',
      cells: 2,
      onSelect: () async {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        if (data?.text != null) {
          insert(data!.text!.trim());
          shell.refresh();
        }
      },
    ),
    MenuItem(
      'Clear',
      cells: 2,
      onSelect: () {
        text = '';
        caret = 0;
      },
    ),
    if (hidden) MenuItem(show ? 'Hide' : 'Show', cells: 2, onSelect: () => show = !show),
    MenuItem('Done', cells: hidden ? 2 : 4, accent: true, onSelect: done),
  ];

  page = MenuPage(
    title: title,
    columns: 10,
    selected: 10,
    items: items,
    keys: () => {
      MenuKey.x: MenuAction('Delete', () {
        backspace();
        shell.refresh();
      }),
      MenuKey.y: MenuAction('Space', () {
        insert(' ');
        shell.refresh();
      }),
      MenuKey.start: MenuAction('Done', done),
    },
    onKey: (key) {
      if (key == MenuKey.pageUp || key == MenuKey.pageDown) {
        caret = (caret + (key == MenuKey.pageUp ? -1 : 1)).clamp(0, text.length);
        return true;
      }
      // After typing on a real keyboard, Enter means done.
      if (key == MenuKey.select && typedOnKeyboard) {
        done();
        return true;
      }
      typedOnKeyboard = false;
      return false;
    },
    onType: (c) {
      typedOnKeyboard = true;
      if (c == '\b') {
        backspace();
      } else {
        insert(c);
      }
      return true;
    },
    header: (context) {
      final scheme = Theme.of(context).colorScheme;
      final shown = show ? text : '•' * text.length;
      final at = caret.clamp(0, shown.length);
      return Container(
        margin: const EdgeInsets.only(bottom: 18),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          border: Border.all(color: scheme.primary, width: 2),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text.rich(
          TextSpan(
            style: const TextStyle(fontSize: 22),
            children: [
              TextSpan(text: shown.substring(0, at)),
              TextSpan(
                text: '|',
                style: TextStyle(color: scheme.primary),
              ),
              TextSpan(text: shown.substring(at)),
            ],
          ),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
      );
    },
  );
  return page;
}

/// A question with buttons, e.g. "Delete saved trailers?".
MenuPage confirmPage({
  required MenuShellController shell,
  required String title,
  required String text,
  required String yes,
  required VoidCallback onYes,
  String no = 'Cancel',
}) => MenuPage(
  title: title,
  text: () => text,
  items: () => [
    MenuItem(no, onSelect: shell.pop),
    MenuItem(
      yes,
      onSelect: () {
        shell.pop();
        onYes();
      },
    ),
  ],
);

/// Long text (a log) with Copy and Close. Opens scrolled to the end of
/// the text (the newest lines), just above the buttons.
MenuPage textPage({
  required MenuShellController shell,
  required String title,
  required String text,
  required VoidCallback onCopied,
}) => MenuPage(
  title: title,
  header: (context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: SelectableText(text, style: const TextStyle(fontFamily: 'Consolas', fontSize: 13)),
  ),
  items: () => [
    MenuItem(
      'Copy',
      detail: 'Copies all of it, to paste into a message.',
      icon: Icons.copy_rounded,
      onSelect: () async {
        await Clipboard.setData(ClipboardData(text: text));
        shell.pop();
        onCopied();
      },
    ),
    MenuItem('Close', icon: Icons.close_rounded, onSelect: shell.pop),
  ],
);
