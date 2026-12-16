import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

enum DownloadProblem { network, httpError, tooBig, cancelled }

class DownloadException implements Exception {
  final DownloadProblem problem;
  final String message;
  const DownloadException(this.problem, this.message);
  @override
  String toString() => message;
}

/// Streams [uri] into [file] (no whole-file buffering). Returns the bytes
/// written. Throws [DownloadException]; a partly written file is deleted.
///
/// [maxBytes]: give up as soon as the file would be bigger than this.
/// [idleTimeout]: give up if no data arrives for this long.
Future<int> downloadTo(
  http.Client client,
  Uri uri,
  File file, {
  int? maxBytes,
  bool Function()? cancelled,
  void Function(int received, int? total)? onProgress,
  Duration idleTimeout = const Duration(seconds: 30),
}) async {
  IOSink? sink;
  var received = 0;
  try {
    final response = await client.send(http.Request('GET', uri)).timeout(idleTimeout);
    if (response.statusCode != 200) {
      await response.stream.drain<void>().catchError((_) {});
      throw DownloadException(DownloadProblem.httpError, 'HTTP ${response.statusCode}');
    }
    final total = response.contentLength;
    if (maxBytes != null && total != null && total > maxBytes) {
      await response.stream.listen(null).cancel();
      throw const DownloadException(DownloadProblem.tooBig, 'Not enough room');
    }
    await file.parent.create(recursive: true);
    sink = file.openWrite();
    await for (final chunk in response.stream.timeout(idleTimeout)) {
      if (cancelled?.call() ?? false) {
        throw const DownloadException(DownloadProblem.cancelled, 'Stopped');
      }
      received += chunk.length;
      if (maxBytes != null && received > maxBytes) {
        throw const DownloadException(DownloadProblem.tooBig, 'Not enough room');
      }
      sink.add(chunk);
      onProgress?.call(received, total);
    }
    await sink.close();
    sink = null;
    return received;
  } catch (e) {
    await sink?.close().catchError((_) {});
    if (await file.exists()) await file.delete().catchError((_) => file);
    if (e is DownloadException) rethrow;
    throw DownloadException(DownloadProblem.network, switch (e) {
      TimeoutException() => 'Download timed out',
      SocketException(:final message) => 'No connection ($message)',
      http.ClientException(:final message) => message,
      _ => '$e',
    });
  }
}
