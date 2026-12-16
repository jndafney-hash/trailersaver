import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trailersaver/core/log.dart';
import 'package:trailersaver/core/result.dart';

import '../helpers.dart';

void main() {
  final uri = Uri.parse('https://api.example/x?key=SECRET&id=1');

  test('retries network errors with backoff, then succeeds', () async {
    var calls = 0;
    final sleeps = <Duration>[];
    final f = fakeFetcher((_) async {
      if (++calls < 3) throw const SocketException('down');
      return json200('{"ok":true}');
    }, sleeps: sleeps);
    final r = await f.getJson(uri);
    expect(r.valueOrNull, {'ok': true});
    expect(calls, 3);
    expect(sleeps, [const Duration(seconds: 2), const Duration(seconds: 4)]);
  });

  test('gives up after max attempts with a network failure', () async {
    final f = fakeFetcher((_) async => throw const SocketException('down'));
    final r = await f.getJson(uri);
    expect(r.failureOrNull?.kind, FailureKind.network);
  });

  test('does not retry a rejected key', () async {
    var calls = 0;
    final f = fakeFetcher((_) async {
      calls++;
      return http.Response('Forbidden', 403);
    });
    final r = await f.getJson(uri);
    expect(r.failureOrNull?.kind, FailureKind.unauthorized);
    expect(calls, 1);
  });

  test('403 counts as rate limiting for keyless store endpoints', () async {
    final f = fakeFetcher((_) async => http.Response('', 403));
    final r = await f.getJson(uri, forbiddenIsRateLimit: true);
    expect(r.failureOrNull?.kind, FailureKind.rateLimited);
  });

  test('non-JSON is a bad response', () async {
    final f = fakeFetcher((_) async => http.Response('<html>', 200));
    expect((await f.getJson(uri)).failureOrNull?.kind, FailureKind.badResponse);
  });

  test('redact hides API keys', () {
    expect(redact('GET $uri failed'), 'GET https://api.example/x?key=***&id=1 failed');
  });
}
