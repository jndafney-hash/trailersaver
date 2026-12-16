import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trailersaver/core/cache/json_cache.dart';
import 'package:trailersaver/core/net/http_fetcher.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

/// A fake clock tests can move forward.
class FakeClock {
  DateTime time = DateTime(2026, 1, 1);
  DateTime call() => time;
  void advance(Duration d) => time = time.add(d);
}

Future<JsonCache> tempCache(String ns, FakeClock clock) async {
  final dir = await Directory.systemTemp.createTemp('trailersaver_test');
  return JsonCache.open(dir, ns, now: clock.call, flushDelay: Duration.zero);
}

/// An HttpFetcher that never really sleeps.
HttpFetcher fakeFetcher(Future<http.Response> Function(http.Request) handler,
        {List<Duration>? sleeps}) =>
    HttpFetcher(MockClient(handler), sleep: (d) async => sleeps?.add(d));

http.Response json200(String body) => http.Response.bytes(utf8.encode(body), 200,
    headers: {'content-type': 'application/json'});
