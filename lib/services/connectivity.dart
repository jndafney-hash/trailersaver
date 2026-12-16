import 'dart:async';

import 'package:http/http.dart' as http;

/// Quick "is the internet there?" check against the Steam store, which is
/// where trailers come from. Any answer at all counts as online.
Future<bool> isOnline(http.Client client, {Duration timeout = const Duration(seconds: 4)}) async {
  try {
    await client.head(Uri.https('store.steampowered.com', '/')).timeout(timeout);
    return true;
  } catch (_) {
    return false;
  }
}
