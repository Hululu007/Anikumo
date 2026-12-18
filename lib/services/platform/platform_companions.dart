import 'dart:convert';
import 'dart:io';

/// Batch 307 (#14/#25/#27/#28): platform companion surfaces —
/// Android Auto browse tree, desktop multi-window launch
/// arguments, Siri intent deep links and the Wear OS payload.
///
/// Everything here is pure data shaping (unit-tested); the
/// platform plumbing lives in the audio handler, the native
/// projects and the settings page. Degradations are stated
/// where they happen, never papered over with fake entries.

/// One work as the companion surfaces see it. [deepLink] is
/// the anikumo:// link that opens it on the phone; companion
/// surfaces never carry stream URLs.
class CompanionEntry {
  const CompanionEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.zone,
    required this.coverUrl,
    required this.deepLink,
  });

  final String id;
  final String title;
  final String subtitle;
  final String zone; // anime | manga | novel | film
  final String coverUrl;
  final String deepLink;

  /// Car and watch surfaces are audio/control only: reading
  /// zones have nothing to play, so they stay off those
  /// lists instead of appearing as dead rows.
  bool get playable => zone == 'anime' || zone == 'film';

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'zone': zone,
        'coverUrl': coverUrl,
        'deepLink': deepLink,
      };
}

/// One node of the Android Auto browse tree.
class CarMediaNode {
  const CarMediaNode({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.coverUrl = '',
    this.browsable = false,
    this.playable = false,
    this.deepLink = '',
  });

  final String id;
  final String title;
  final String subtitle;
  final String coverUrl;
  final bool browsable;
  final bool playable;
  final String deepLink;
}

abstract final class CarMediaTree {
  static const rootId = 'root';
  static const continueId = 'continue';
  static const favoritesId = 'favorites';

  /// Builds parent-id -> children for the whole tree.
  /// [continueLabel]/[favoritesLabel] arrive localized from
  /// the caller so this stays pure.
  static Map<String, List<CarMediaNode>> build({
    required List<CompanionEntry> continueEntries,
    required List<CompanionEntry> favorites,
    required String continueLabel,
    required String favoritesLabel,
  }) {
    List<CarMediaNode> leaves(
      String parent,
      List<CompanionEntry> entries,
    ) =>
        [
          for (final entry in entries.where((e) => e.playable))
            CarMediaNode(
              id: '$parent/${entry.id}',
              title: entry.title,
              subtitle: entry.subtitle,
              coverUrl: entry.coverUrl,
              playable: true,
              deepLink: entry.deepLink,
            ),
        ];
    return {
      rootId: [
        CarMediaNode(
          id: continueId,
          title: continueLabel,
          browsable: true,
        ),
        CarMediaNode(
          id: favoritesId,
          title: favoritesLabel,
          browsable: true,
        ),
      ],
      continueId: leaves(continueId, continueEntries),
      favoritesId: leaves(favoritesId, favorites),
    };
  }

  /// Finds a playable node by its tree id, or null.
  static CarMediaNode? findPlayable(
    Map<String, List<CarMediaNode>> tree,
    String mediaId,
  ) {
    for (final children in tree.values) {
      for (final node in children) {
        if (node.id == mediaId && node.playable) return node;
      }
    }
    return null;
  }
}

/// Desktop multi-window (#25): no multi-window plugin is
/// bundled, so a new window is a new process of the same
/// executable carrying `--anikumo-route=<deep link>`. Each
/// window is a full independent instance: library data is
/// shared through the same on-disk store, live playback
/// state is not shared between windows.
abstract final class DesktopMultiWindow {
  static const routeArgPrefix = '--anikumo-route=';

  static bool get supported =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// The deep link a launch-argument list asks for, if any.
  /// Only anikumo:// links are accepted; anything else is
  /// ignored so a stray argument cannot steer the app.
  static Uri? routeFromArgs(List<String> args) {
    for (final arg in args) {
      if (!arg.startsWith(routeArgPrefix)) continue;
      final uri = Uri.tryParse(arg.substring(routeArgPrefix.length));
      if (uri != null && uri.scheme == 'anikumo') return uri;
    }
    return null;
  }

  static List<String> argsForRoute(Uri deepLink) =>
      ['$routeArgPrefix$deepLink'];

  /// Spawns a sibling instance pointed at [deepLink].
  /// Returns false off-desktop or when the spawn fails; the
  /// caller surfaces that instead of pretending a window
  /// opened.
  static Future<bool> openWindow(Uri deepLink) async {
    if (!supported) return false;
    try {
      await Process.start(
        Platform.resolvedExecutable,
        argsForRoute(deepLink),
        mode: ProcessStartMode.detached,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Siri / Shortcuts intents (#27): each intent is just a
/// named deep link, so the Swift side stays a thin shell
/// and the landing logic is the existing deep-link path.
abstract final class SiriIntents {
  static const continueWatching = 'continueWatching';
  static const openFollowing = 'openFollowing';
  static const searchWork = 'searchWork';

  static Uri? deepLinkFor(String intent, {String query = ''}) {
    switch (intent) {
      case continueWatching:
        return Uri.parse('anikumo://continue');
      case openFollowing:
        return Uri.parse('anikumo://following');
      case searchWork:
        final trimmed = query.trim();
        if (trimmed.isEmpty) return null;
        return Uri(
          scheme: 'anikumo',
          host: 'search',
          queryParameters: {'query': trimmed},
        );
      default:
        return null;
    }
  }
}

/// Wear OS payload (#28): the watch mirrors the phone's
/// media session for playback control and receives update
/// reminders as rich notifications; this payload is the
/// continue list the settings page previews and the
/// notification builder embeds. There is no standalone
/// watch app in this batch — stated in settings, not faked.
abstract final class WearCompanion {
  static const maxEntries = 8;

  static List<CompanionEntry> watchEntries(
    List<CompanionEntry> continueEntries,
  ) =>
      continueEntries.where((e) => e.playable).take(maxEntries).toList();

  static String encodePayload({
    required List<CompanionEntry> continueEntries,
    required bool playing,
    required String nowPlayingTitle,
  }) =>
      jsonEncode({
        'version': 1,
        'playing': playing,
        'nowPlayingTitle': nowPlayingTitle,
        'continue': [
          for (final entry in watchEntries(continueEntries)) entry.toJson(),
        ],
      });

  static Map<String, Object?>? decodePayload(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['version'] == 1) {
        return decoded.cast<String, Object?>();
      }
    } catch (_) {
      // A corrupt payload is dropped, never half-applied.
    }
    return null;
  }
}
