import 'package:anikumo/request/core/dio_factory.dart';
import 'package:anikumo/services/i18n/app_language.dart';
import 'package:anikumo/services/tmdb/tmdb_episodes.dart';

/// Batch 305 (#18): trailers / teasers for the film
/// detail page, from the same TMDB channel (and key
/// resolution) as the catalog service.
///
/// The videos endpoint carries no duration field, so
/// the rail shows type + site + publish date instead of
/// inventing a runtime. Playback is external: these are
/// hosted on video sites whose streams the in-app
/// player cannot take directly, so a tap opens the
/// watch page and the UI says so.
class TmdbVideo {
  final String key;
  final String site;
  final String type;
  final String name;
  final bool official;
  final String publishedAt;

  const TmdbVideo({
    required this.key,
    required this.site,
    required this.type,
    required this.name,
    required this.official,
    required this.publishedAt,
  });

  static TmdbVideo? fromJson(dynamic json) {
    if (json is! Map) return null;
    final key = json['key']?.toString().trim() ?? '';
    final site = json['site']?.toString().trim() ?? '';
    if (key.isEmpty || site.isEmpty) return null;
    return TmdbVideo(
      key: key,
      site: site,
      type: json['type']?.toString().trim() ?? '',
      name: json['name']?.toString().trim() ?? '',
      official: json['official'] == true,
      publishedAt: json['published_at']?.toString() ?? '',
    );
  }

  /// External watch page, or '' for a site we cannot
  /// address (such entries are filtered out upstream).
  String get watchUrl => switch (site.toLowerCase()) {
    'youtube' => 'https://www.youtube.com/watch?v=$key',
    'vimeo' => 'https://vimeo.com/$key',
    _ => '',
  };

  /// Still frame for the rail card; only YouTube
  /// exposes a predictable thumbnail URL.
  String get thumbnailUrl => site.toLowerCase() == 'youtube'
      ? 'https://i.ytimg.com/vi/$key/hqdefault.jpg'
      : '';

  String get publishedDate =>
      publishedAt.length >= 10 ? publishedAt.substring(0, 10) : '';
}

/// Pure parse + ordering, split out for tests: trailers
/// first, then teasers / clips / featurettes; official
/// uploads ahead of fan ones within a type; newest
/// first after that. Entries without a watch URL drop.
List<TmdbVideo> parseTmdbVideos(dynamic data, {int limit = 12}) {
  final results = data is Map ? data['results'] : null;
  if (results is! List) return const [];
  const typeRank = {
    'trailer': 0,
    'teaser': 1,
    'clip': 2,
    'featurette': 3,
    'behind the scenes': 4,
    'bloopers': 5,
    'opening credits': 6,
  };
  final videos = [
    for (final raw in results)
      if (TmdbVideo.fromJson(raw) case final video?)
        if (video.watchUrl.isNotEmpty) video,
  ];
  videos.sort((a, b) {
    final rankA = typeRank[a.type.toLowerCase()] ?? 9;
    final rankB = typeRank[b.type.toLowerCase()] ?? 9;
    if (rankA != rankB) return rankA.compareTo(rankB);
    if (a.official != b.official) return a.official ? -1 : 1;
    return b.publishedAt.compareTo(a.publishedAt);
  });
  return videos.take(limit).toList();
}

abstract final class TmdbVideosService {
  static const String _apiBase = 'https://api.themoviedb.org/3';

  static bool get hasKey => TmdbEpisodeService.hasKey;

  /// Trailers for one work; empty without a key or on
  /// any failure (enrichment never breaks the page).
  /// Falls back to the English list when the localized
  /// one is empty — trailers are often only uploaded
  /// under en-US.
  static Future<List<TmdbVideo>> videos({
    required int tmdbId,
    required bool isSeries,
  }) async {
    if (!hasKey || tmdbId <= 0) return const [];
    final kind = isSeries ? 'tv' : 'movie';
    try {
      var parsed = parseTmdbVideos(await _get('/$kind/$tmdbId/videos'));
      if (parsed.isEmpty) {
        parsed = parseTmdbVideos(
          await _get('/$kind/$tmdbId/videos', language: 'en-US'),
        );
      }
      return parsed;
    } catch (_) {
      return const [];
    }
  }

  static Future<dynamic> _get(String path, {String? language}) async {
    final response = await DioFactory.apiDio.get(
      '$_apiBase$path',
      queryParameters: {
        'api_key': TmdbEpisodeService.effectiveKey,
        'language': language ?? tmdbLanguageForCurrentMode(),
      },
    );
    return response.data;
  }
}
