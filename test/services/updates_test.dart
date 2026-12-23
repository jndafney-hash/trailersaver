import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:trailersaver/core/result.dart';
import 'package:trailersaver/services/updates.dart';

import '../helpers.dart';

void main() {
  test('finds a newer build and installs it', () async {
    final fetcher = fakeFetcher(
      (req) async =>
          json200('{"build": 12, "zip": "TrailerSaver-windows.zip", "notes": "Offline mode"}'),
    );
    UpdateInfo? installed;
    final updates = Updates(
      fetcher: fetcher,
      currentBuild: 10,
      installer: (client, info, progress) async {
        installed = info;
        progress(1);
        return const Ok(null);
      },
    );
    await updates.check();
    expect(updates.state, UpdateState.available);
    expect(
      updates.available!.zipUrl.toString(),
      'https://github.com/jndafney-hash/trailersaver/releases/download/latest/TrailerSaver-windows.zip',
    );
    expect(updates.available!.notes, 'Offline mode');

    await updates.install();
    expect(installed!.build, 12);
    expect(updates.state, UpdateState.installing);
  });

  test('same build is up to date; missing release explains why', () async {
    final same = Updates(
      fetcher: fakeFetcher((_) async => json200('{"build": 10, "zip": "a.zip"}')),
      currentBuild: 10,
    );
    await same.check();
    expect(same.state, UpdateState.upToDate);

    final missing = Updates(
      fetcher: fakeFetcher((_) async => http.Response('Not Found', 404)),
      currentBuild: 10,
    );
    await missing.check();
    expect(missing.state, UpdateState.error);
    expect(missing.error, contains('public'));
  });

  test('downloads only from the same secure site, with a valid fingerprint', () {
    final versionUrl = Updates.versionUrl;
    final sha = 'AB' * 32;
    final ok = UpdateInfo.parse({
      'build': 5,
      'zip': 'TrailerSaver-windows.zip',
      'zipSha256': sha,
      'apk': 'TrailerSaver-android.apk',
    }, versionUrl)!;
    expect(ok.zipUrl.host, 'github.com');
    expect(ok.zipSha256, 'ab' * 32);
    expect(ok.apkUrl!.host, 'github.com');

    expect(
      UpdateInfo.parse({'build': 5, 'zip': 'https://example.com/evil.zip'}, versionUrl),
      isNull,
    );
    expect(UpdateInfo.parse({'build': 5, 'zip': 'http://github.com/x.zip'}, versionUrl), isNull);
    final noApk = UpdateInfo.parse({
      'build': 5,
      'zip': 'a.zip',
      'apk': '//example.com/evil.apk',
      'zipSha256': 'not-a-fingerprint',
    }, versionUrl)!;
    expect(noApk.apkUrl, isNull);
    expect(noApk.zipSha256, isNull);
  });
}
