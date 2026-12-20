import '../core/models/launch_target.dart';

/// Store-specific launch targets. Pure functions so they are easy to test.
/// Only Steam is used in milestone 1; the rest are here for the sources
/// that come next (see CLAUDE.md).
abstract final class LaunchUris {
  static LaunchTarget steam(String appId) => UriLaunch('steam://rungameid/$appId');

  /// Opens Steam's install dialog for a game that isn't installed.
  static LaunchTarget steamInstall(String appId) => UriLaunch('steam://install/$appId');

  static LaunchTarget epic({
    required String namespace,
    required String catalogItemId,
    required String appName,
  }) => UriLaunch(
    'com.epicgames.launcher://apps/'
    '${Uri.encodeComponent(namespace)}%3A'
    '${Uri.encodeComponent(catalogItemId)}%3A'
    '${Uri.encodeComponent(appName)}?action=launch&silent=true',
  );

  /// Epic's install screen; [app] is the launcher's app id (it may be
  /// `namespace%3AcatalogId%3AappName`, already encoded).
  static LaunchTarget epicInstall(String app) =>
      UriLaunch('com.epicgames.launcher://apps/$app?action=install');

  /// Microsoft Store page by package family name (Xbox / Game Pass).
  static LaunchTarget microsoftStorePfn(String pfn) =>
      UriLaunch('ms-windows-store://pdp/?PFN=${Uri.encodeQueryComponent(pfn)}');

  /// Microsoft Store page by product id (e.g. 9NBLGGH4R315).
  static LaunchTarget microsoftStoreProduct(String productId) =>
      UriLaunch('ms-windows-store://pdp/?ProductId=$productId');

  /// Microsoft Store search, when the game's id isn't one the store knows.
  static LaunchTarget microsoftStoreSearch(String title) =>
      UriLaunch('ms-windows-store://search/?query=${Uri.encodeQueryComponent(title)}');

  static LaunchTarget gog(String gameId) => UriLaunch('goggalaxy://openGameView/$gameId');

  static LaunchTarget ubisoft(String gameId) => UriLaunch('uplay://launch/$gameId/0');

  static LaunchTarget battlenet(String productCode) => UriLaunch('battlenet://$productCode');

  /// Opens Winhanced itself (its registered link with no game in it).
  static LaunchTarget winhanced() => const UriLaunch('winhanced://');

  /// Starts a Microsoft Store / Xbox app (`shell:AppsFolder\<PFN>!App`).
  static LaunchTarget windowsApp(String shellPath) => CommandLaunch('explorer.exe', [shellPath]);

  static LaunchTarget playnite(String playniteGameId) =>
      UriLaunch('playnite://playnite/start/$playniteGameId');

  /// DroidDeck (Steam on Android): start a game by its DroidDeck/Steam id.
  /// Only the action is named, so whichever DroidDeck build is installed
  /// answers (see DroidDeck's docs/frontend-integration.md).
  static LaunchTarget droidDeck(String appId, {String source = 'STEAM'}) => IntentLaunch(
    action: 'com.droiddeck.launcher.LAUNCH_GAME',
    extras: {
      'app_id': IntentExtra.string(IntentValue.text(appId)),
      'game_source': IntentExtra.string(IntentValue.text(source)),
    },
  );
}
