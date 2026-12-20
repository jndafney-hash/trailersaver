import 'dart:io';
import 'dart:ui';

import 'package:screen_retriever/screen_retriever.dart';

import '../core/log.dart';

/// A monitor connected to this PC.
class Monitor {
  /// Windows' name for it (`\\.\DISPLAY2`); stable while it stays plugged
  /// into the same port. Saved in settings.
  final String id;
  final bool primary;

  /// Position and size in physical pixels (whole Windows desktop space).
  final Rect bounds;

  const Monitor({required this.id, required this.primary, required this.bounds});

  /// "Monitor 2 · 2560 × 1440".
  String label(int index) =>
      'Monitor ${index + 1}${primary ? ' (main)' : ''} · '
      '${bounds.width.round()} × ${bounds.height.round()}';
}

abstract final class Monitors {
  static bool get supported => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Every monitor, main one first. Empty if they can't be read.
  static Future<List<Monitor>> all() async {
    if (!supported) return const [];
    try {
      final primary = await screenRetriever.getPrimaryDisplay();
      final displays = await screenRetriever.getAllDisplays();
      final list =
          [
            for (final d in displays)
              Monitor(id: d.name ?? d.id, primary: _same(d, primary), bounds: _physical(d)),
          ]..sort((a, b) {
            if (a.primary != b.primary) return a.primary ? -1 : 1;
            return a.bounds.left.compareTo(b.bounds.left);
          });
      return list;
    } catch (e) {
      log('Could not list monitors', error: e);
      return const [];
    }
  }

  static bool _same(Display a, Display b) =>
      (a.name ?? a.id) == (b.name ?? b.id) && a.visiblePosition == b.visiblePosition;

  /// screen_retriever reports each monitor in its own scaled units; turn
  /// that back into physical pixels so monitors can be compared.
  static Rect _physical(Display d) {
    final scale = (d.scaleFactor ?? 1).toDouble();
    final pos = d.visiblePosition ?? Offset.zero;
    return Rect.fromLTWH(
      pos.dx * scale,
      pos.dy * scale,
      d.size.width * scale,
      d.size.height * scale,
    );
  }

  /// The monitors to play on for the saved [ids]: the matching ones, or
  /// just the main monitor if none match (unplugged, or nothing chosen).
  static List<Monitor> pick(List<Monitor> all, List<String> ids) {
    final chosen = all.where((m) => ids.contains(m.id)).toList();
    if (chosen.isNotEmpty) return chosen;
    final main = all.where((m) => m.primary).firstOrNull ?? all.firstOrNull;
    return [?main];
  }
}
