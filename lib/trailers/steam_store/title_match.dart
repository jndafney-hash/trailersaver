/// Normalises game titles so the same game from different stores compares
/// equal: "DOOM® Eternal – Deluxe Edition" and "Doom Eternal" both become
/// "doom eternal". Kept strict on purpose: a wrong trailer is worse than none.
String normalizeTitle(String title) {
  var t = title.toLowerCase();
  t = t.replaceAll(RegExp(r'[™®©]'), '');
  t = t.replaceAll('&', ' and ');
  t = t.replaceAll(RegExp(r"['’`]"), '');
  t = t.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  t = t.replaceFirst(RegExp(r'^the '), '');
  // Edition / platform suffixes that stores add or drop.
  const suffixes = [
    'game of the year edition',
    'goty edition',
    'goty',
    'definitive edition',
    'complete edition',
    'deluxe edition',
    'standard edition',
    'enhanced edition',
    'ultimate edition',
    'gold edition',
    'directors cut',
    'remastered',
    'pc edition',
    'windows edition',
    'for windows',
    'windows 10',
    'pc',
  ];
  var changed = true;
  while (changed) {
    changed = false;
    for (final s in suffixes) {
      if (t.endsWith(' $s')) {
        t = t.substring(0, t.length - s.length - 1).trim();
        changed = true;
      }
    }
  }
  return t.replaceAll(RegExp(r'\s+'), ' ');
}
