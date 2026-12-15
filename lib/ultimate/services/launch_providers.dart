import '../data/external_game.dart';
import '../data/game_ref.dart';

/// One way to leave RewindBox for a game, tried in order.
class LaunchAttempt {
  const LaunchAttempt(Uri this.uri, this.label, {this.opensGame = true})
    : bundleId = '';

  /// Opens the app itself, see `DirectAppLauncher`.
  const LaunchAttempt.app(this.bundleId, this.label, {this.opensGame = true})
    : uri = null;

  final Uri? uri;
  final String bundleId;
  final String label;

  /// False when the target only opens an app, where the game is then picked
  /// by hand.
  final bool opensGame;
}

/// A streaming client. Moonlight or another one is added by implementing this
/// class and listing it in [StreamingProviders.all]; nothing else changes.
abstract class StreamingProvider {
  const StreamingProvider();

  String get id;
  String get name;

  /// Identifier of the client, to open it without a game.
  String get bundleId;

  /// Shortcut used when iOS refuses to open the client directly.
  String get defaultShortcut;

  /// A link that starts [game] directly, or null when the client documents
  /// none.
  Uri? gameUri(ExternalGame game);
}

/// Steam Link on iOS.
///
/// Valve documents no link that makes the iOS app start a given game, so
/// [gameUri] is null and only the app is opened. `steam://run/<id>` belongs
/// to the desktop client. `steamlink://` is the address of Remote Play
/// invitations: opening it without one makes Steam Link report "could not
/// locate remote play invitation" (seen on a device on 15 December 2026), so
/// it is never used. Pairing and streaming settings stay in Steam Link.
class SteamLinkProvider extends StreamingProvider {
  const SteamLinkProvider();

  @override
  String get id => 'steam_link';
  @override
  String get name => 'Steam Link';
  @override
  String get bundleId => 'com.valvesoftware.SteamLink17';
  @override
  String get defaultShortcut => 'Steam Link';
  @override
  Uri? gameUri(ExternalGame game) => null;
}

abstract final class StreamingProviders {
  static const List<StreamingProvider> all = [SteamLinkProvider()];

  static StreamingProvider of(String id) =>
      all.firstWhere((provider) => provider.id == id, orElse: () => all.first);
}

abstract final class LaunchPlanner {
  /// Schemes that start a call, a message or run content in place.
  static const Set<String> _refused = {
    'javascript', 'data', 'file', 'about', 'blob', //
    'tel', 'telprompt', 'sms', 'mailto', 'facetime', 'facetime-audio',
  };

  static Uri shortcut(String name) => Uri.parse(
    'shortcuts://run-shortcut?name=${Uri.encodeComponent(name.trim())}',
  );

  /// Parses a user-entered link; null when it cannot be launched.
  static Uri? parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || !uri.hasScheme) return null;
    return _refused.contains(uri.scheme.toLowerCase()) ? null : uri;
  }

  static String? problem(ExternalGame game) {
    if (game.title.trim().isEmpty) return 'Enter a title.';
    return switch (game.method) {
      LaunchMethod.shortcut when game.shortcutName.trim().isEmpty =>
        'Enter the exact name of the Apple Shortcut.',
      LaunchMethod.url when parse(game.launchUrl) == null =>
        'Enter a full link, for example mygame://',
      LaunchMethod.provider when game.system == ExternalSystems.ios =>
        'Choose an Apple Shortcut or a custom URL.',
      _ => null,
    };
  }

  /// [appShortcut] opens the streaming app when its own link is refused.
  static List<LaunchAttempt> plan(
    ExternalGame game, {
    String appShortcut = '',
  }) {
    final attempts = <LaunchAttempt>[];
    void add(Uri? uri, String label, {bool opensGame = true}) {
      if (uri == null || attempts.any((entry) => entry.uri == uri)) return;
      attempts.add(LaunchAttempt(uri, label, opensGame: opensGame));
    }

    if (game.method == LaunchMethod.url) {
      add(parse(game.launchUrl), 'custom URL');
    }
    if (game.system == ExternalSystems.ios && game.bundleId.isNotEmpty) {
      attempts.add(LaunchAttempt.app(game.bundleId, 'the app itself'));
    }
    if (game.method != LaunchMethod.provider &&
        game.shortcutName.trim().isNotEmpty) {
      add(shortcut(game.shortcutName), 'shortcut "${game.shortcutName}"');
    }
    if (game.system == ExternalSystems.pc) {
      final provider = StreamingProviders.of(game.provider);
      add(provider.gameUri(game), provider.name);
      attempts.add(
        LaunchAttempt.app(provider.bundleId, provider.name, opensGame: false),
      );
      final name = appShortcut.trim().isEmpty
          ? provider.defaultShortcut
          : appShortcut.trim();
      add(shortcut(name), 'shortcut "$name"', opensGame: false);
    }
    return attempts;
  }
}
