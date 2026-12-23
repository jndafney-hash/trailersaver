import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../log.dart';
import '../result.dart';
import 'rate_limiter.dart';

/// GETs JSON with a timeout, retries with backoff, optional rate limiting,
/// and turns every error into a [Failure].
class HttpFetcher {
  final http.Client client;
  final Duration timeout;
  final int maxAttempts;
  final Duration baseBackoff;
  final Duration rateLimitPause;
  final Future<void> Function(Duration) _sleep;

  HttpFetcher(
    this.client, {
    this.timeout = const Duration(seconds: 15),
    this.maxAttempts = 3,
    this.baseBackoff = const Duration(seconds: 2),
    this.rateLimitPause = const Duration(seconds: 60),
    Future<void> Function(Duration)? sleep,
  }) : _sleep = sleep ?? Future.delayed;

  /// [forbiddenIsRateLimit]: the Steam store answers 403 (not 429) when a
  /// client asks too fast; for keyless endpoints treat 403 as "slow down".
  Future<Result<Object?>> getJson(
    Uri uri, {
    RateLimiter? limiter,
    bool forbiddenIsRateLimit = false,
  }) async {
    Failure? last;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final result =
          await (limiter?.run(() => _once(uri, forbiddenIsRateLimit)) ??
              _once(uri, forbiddenIsRateLimit));
      switch (result) {
        case Ok():
          return result;
        case Err(:final failure):
          last = failure;
          log('GET $uri failed (attempt $attempt/$maxAttempts): $failure');
          if (attempt == maxAttempts) break;
          if (failure.kind == FailureKind.rateLimited) {
            // Slow everyone down, not just this request.
            limiter?.pause(rateLimitPause);
            if (limiter == null) await _sleep(rateLimitPause);
          } else if (failure.kind == FailureKind.network) {
            await _sleep(baseBackoff * (1 << (attempt - 1)));
          } else {
            return result; // Retrying won't fix a bad key or bad data.
          }
      }
    }
    return Err(last!);
  }

  Future<Result<Object?>> _once(Uri uri, bool forbiddenIsRateLimit) async {
    final http.Response response;
    try {
      response = await client.get(uri).timeout(timeout);
    } on TimeoutException {
      return const Err(Failure(FailureKind.network, 'Request timed out'));
    } on SocketException catch (e) {
      return Err(Failure(FailureKind.network, 'No connection (${e.message})'));
    } on http.ClientException catch (e) {
      return Err(Failure(FailureKind.network, redact(e.message)));
    } on HandshakeException catch (e) {
      return Err(Failure(FailureKind.network, 'Secure connection failed (${e.message})'));
    }

    final code = response.statusCode;
    if (code == 429 || (code == 403 && forbiddenIsRateLimit)) {
      return const Err(Failure(FailureKind.rateLimited, 'Too many requests'));
    }
    if (code == 401 || code == 403) {
      return Err(Failure(FailureKind.unauthorized, 'HTTP $code'));
    }
    if (code >= 500) {
      return Err(Failure(FailureKind.network, 'Server error HTTP $code'));
    }
    if (code != 200) {
      return Err(Failure(FailureKind.badResponse, 'HTTP $code'));
    }
    try {
      return Ok(jsonDecode(utf8.decode(response.bodyBytes)));
    } on FormatException {
      return const Err(Failure(FailureKind.badResponse, 'Response was not JSON'));
    }
  }
}
