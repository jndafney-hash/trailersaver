import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/core/cache/json_cache.dart';

import '../helpers.dart';

void main() {
  test('fresh entries are returned, expired ones only via getStale', () async {
    final clock = FakeClock();
    final cache = await tempCache('t', clock);
    cache.put('a', [1, 2]);
    expect(cache.get('a', const Duration(hours: 1)), [1, 2]);
    clock.advance(const Duration(hours: 2));
    expect(cache.get('a', const Duration(hours: 1)), isNull);
    expect(cache.getStale('a'), [1, 2]);
  });

  test('persists to disk and reloads', () async {
    final clock = FakeClock();
    final cache = await tempCache('p', clock);
    cache.put('k', {'x': 'y'});
    await cache.flush();
    final reopened = await JsonCache.open(cache.file.parent, 'p', now: clock.call);
    expect(reopened.get('k', const Duration(days: 1)), {'x': 'y'});
  });

  test('a corrupt file is ignored instead of crashing', () async {
    final dir = await Directory.systemTemp.createTemp('trailersaver_test');
    File('${dir.path}/bad.json').writeAsStringSync('{not json');
    final cache = await JsonCache.open(dir, 'bad');
    expect(cache.getStale('anything'), isNull);
  });
}
