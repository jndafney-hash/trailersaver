import 'package:material_ui/material_ui.dart';

import '../core/models/game.dart';
import '../core/models/store.dart';

/// One colour per platform, used everywhere a platform is shown (title
/// card, launch screen, Systems, See all trailers). The user chose Steam
/// blue, GOG purple, Epic red, Amazon orange, Xbox green; the rest were
/// left to us.
Color storeColor(Store store) => switch (store) {
  Store.steam => const Color(0xFF1A9FFF),
  Store.gog => const Color(0xFFA855F7),
  Store.epic => const Color(0xFFE53935),
  Store.amazon => const Color(0xFFFF9900),
  Store.xbox => const Color(0xFF3CC13B),
  Store.playstation => const Color(0xFF6E7BFF),
  Store.ea => const Color(0xFFFF4FA3),
  Store.ubisoft => const Color(0xFF00BFA5),
  Store.battlenet => const Color(0xFF00D4FF),
  Store.emulated => const Color(0xFFFFC400),
  Store.other => const Color(0xFF9AA3B5),
};

Color gameColor(Game game) => storeColor(game.store);

/// For places that only know the label shown ("Steam", "PS5", or an
/// emulated system's name like "SNES").
Color platformColorForLabel(String label) {
  final l = label.trim().toLowerCase();
  if (l == 'ps5' || l.startsWith('playstation')) return storeColor(Store.playstation);
  for (final s in Store.values) {
    if (s.label.toLowerCase() == l || s.name == l) return storeColor(s);
  }
  // Emulated systems are shown by their own name.
  return storeColor(Store.emulated);
}
