import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/platform/winhanced_links.dart';

void main() {
  test('finds winhanced:// links as plain and UTF-16 text', () {
    final plain = latin1.encode('xx winhanced://library\x00 yy');
    final wide = <int>[
      for (final c in 'zz winhanced://game/{id}/install"'.codeUnits) ...[c, 0],
    ];
    expect(WinhancedLinks.linksIn([...plain, 0, ...wide]), {
      'winhanced://library',
      'winhanced://game/{id}/install',
    });
  });
}
