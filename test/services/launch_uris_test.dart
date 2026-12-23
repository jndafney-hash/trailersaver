import 'package:flutter_test/flutter_test.dart';
import 'package:trailersaver/core/models/launch_target.dart';
import 'package:trailersaver/services/launch_uris.dart';

String uri(LaunchTarget t) => (t as UriLaunch).uri;

void main() {
  test('store URI schemes', () {
    expect(uri(LaunchUris.steam('620')), 'steam://rungameid/620');
    expect(uri(LaunchUris.gog('1207658924')), 'goggalaxy://openGameView/1207658924');
    expect(uri(LaunchUris.ubisoft('635')), 'uplay://launch/635/0');
    expect(uri(LaunchUris.battlenet('Pro')), 'battlenet://Pro');
    expect(
      uri(LaunchUris.epic(namespace: 'ns', catalogItemId: 'cat', appName: 'Fortnite')),
      'com.epicgames.launcher://apps/ns%3Acat%3AFortnite?action=launch&silent=true',
    );
  });
}
