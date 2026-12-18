import 'dart:convert';

import 'package:path/path.dart' as p;

import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/liuguang/tmdb_enrich.dart';
import 'package:anikumo/services/local_media/local_video_library.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/async_serial_queue.dart';

String _halfWidth(String text) => String.fromCharCodes(
  text.runes.map(
    (r) => r == 0x3000 ? 0x20 : (r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r),
  ),
);

String localPosterCacheKey(String title) =>
    _halfWidth(title).trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

class LocalVideoName {
  const LocalVideoName(this.title, {this.season, this.episode});
  final String title;
  final int? season;
  final int? episode;
}

const _numbers = r'[0-9零〇一二两兩三四五六七八九十百]+';
final _seasonEpisode = RegExp(
  r'[\s._-]+S(\d+)\s*E(\d+)$',
  caseSensitive: false,
);
final _chineseEpisode = RegExp('(?:\\s*第($_numbers)季)?\\s*第($_numbers)[集话話]\$');
final _dashEpisode = RegExp(
  r'\s+-\s*(\d{1,3})(?:v\d+)?$',
  caseSensitive: false,
);
final _releaseSuffix = RegExp(
  r'\s*(?:\[[^\[\]]+\]|\((?:\d{3,4}[pi]|[xh]26[45]|HEVC|AV1|AAC|WEB[- ]?DL|BluRay)[^()]*\))$',
  caseSensitive: false,
);
final _releaseGroup = RegExp(r'^(?:\[[^\[\]]+\]|【[^【】]+】)\s*');

int? _parseNumber(String? text) {
  if (text == null) return null;
  final decimal = int.tryParse(text);
  if (decimal != null) return decimal;
  var result = 0;
  var digit = 0;
  const digits = {
    '零': 0,
    '〇': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '兩': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  for (final char in text.split('')) {
    if (char == '十' || char == '百') {
      result += (digit == 0 ? 1 : digit) * (char == '十' ? 10 : 100);
      digit = 0;
    } else {
      digit = digit * 10 + (digits[char] ?? int.parse(char));
    }
  }
  return result + digit;
}

LocalVideoName parseLocalVideoName(String filename) {
  final stem = _halfWidth(
    isLocalVideoFile(filename)
        ? p.basenameWithoutExtension(filename)
        : p.basename(filename),
  ).trim();
  var core = stem;
  final prefix = _releaseGroup.firstMatch(core);
  if (prefix != null && prefix.end < core.length) {
    core = core.substring(prefix.end);
  }
  var suffix = _releaseSuffix.firstMatch(core);
  while (suffix != null && suffix.start > 0) {
    core = core.substring(0, suffix.start).trimRight();
    suffix = _releaseSuffix.firstMatch(core);
  }
  final se = _seasonEpisode.firstMatch(core);
  final cn = _chineseEpisode.firstMatch(core);
  final dash = _dashEpisode.firstMatch(core);
  final match = se ?? cn ?? dash;
  if (match != null && match.start > 0) {
    var title = core.substring(0, match.start).trim();
    if (se != null) title = title.replaceAll(RegExp(r'[._]+'), ' ').trim();
    if (title.isNotEmpty) {
      return LocalVideoName(
        title,
        season: _parseNumber(se?.group(1) ?? cn?.group(1)),
        episode: _parseNumber(se?.group(2) ?? cn?.group(2) ?? dash?.group(1)),
      );
    }
  }
  // Keep an unparsed film's title intact, including edition/year suffixes.
  return LocalVideoName(stem.isEmpty ? filename : stem);
}

class LocalPosterEpisode {
  const LocalPosterEpisode(this.entry, this.name);
  final LocalVideoEntry entry;
  final LocalVideoName name;
}

class LocalPosterGroup {
  LocalPosterGroup(this.key, this.title, Iterable<LocalPosterEpisode> episodes)
    : episodes = List.unmodifiable(episodes);
  final String key;
  final String title;
  final List<LocalPosterEpisode> episodes;
}

List<LocalPosterGroup> groupLocalPosters(Iterable<LocalVideoEntry> entries) {
  final groups = <String, List<LocalPosterEpisode>>{};
  for (final entry in entries) {
    final name = parseLocalVideoName(entry.name);
    groups
        .putIfAbsent(localPosterCacheKey(name.title), () => [])
        .add(LocalPosterEpisode(entry, name));
  }
  return [
    for (final group in groups.entries)
      LocalPosterGroup(
        group.key,
        group.value.first.name.title,
        group.value..sort((a, b) {
          final season = (a.name.season ?? 1).compareTo(b.name.season ?? 1);
          if (season != 0) return season;
          final episode = (a.name.episode ?? 0).compareTo(b.name.episode ?? 0);
          if (episode != 0) return episode;
          final name = compareNaturalNames(a.entry.name, b.entry.name);
          return name != 0 ? name : a.entry.path.compareTo(b.entry.path);
        }),
      ),
  ]..sort((a, b) => compareNaturalNames(a.title, b.title));
}

enum LocalPosterSource { bangumi, tmdb }

class LocalPosterMatch {
  const LocalPosterMatch({
    required this.source,
    required this.id,
    required this.title,
    this.aliases = const [],
    this.year,
    this.poster = '',
    this.summary = '',
    this.series = true,
  });
  final LocalPosterSource source;
  final int id;
  final String title;
  final List<String> aliases;
  final int? year;
  final String poster;
  final String summary;
  final bool series;

  Map<String, Object?> toJson() => {
    'source': source.name,
    'id': id,
    'title': title,
    'year': year,
    'poster': poster,
    'summary': summary,
    'series': series,
  };

  static LocalPosterMatch fromJson(Map value) => LocalPosterMatch(
    source: LocalPosterSource.values.byName(value['source'] as String),
    id: value['id'] as int,
    title: value['title'] as String,
    year: value['year'] as int?,
    poster: value['poster'] as String,
    summary: value['summary'] as String,
    series: value['series'] as bool,
  );
}

/// Prefer a unique exact catalogue match over a guessed fuzzy result.
LocalPosterMatch? chooseLocalPoster(
  String title,
  List<LocalPosterMatch> candidates, {
  required bool episodic,
}) {
  final key = localPosterCacheKey(title);
  for (final source in LocalPosterSource.values) {
    final exact = candidates
        .where(
          (m) =>
              m.source == source &&
              !(episodic && source == LocalPosterSource.tmdb && !m.series) &&
              [
                m.title,
                ...m.aliases,
              ].any((name) => localPosterCacheKey(name) == key),
        )
        .toList();
    if (exact.length > 1) return null;
    if (exact.length == 1) return exact.single;
  }
  return null;
}

Future<List<LocalPosterMatch>> searchLocalPosters(String query) async {
  final (bangumi, tmdb) = await (
    BangumiApi.bangumiSearch(
      query,
      limit: 12,
    ).timeout(const Duration(seconds: 10), onTimeout: () => null),
    TmdbEnrichService.instance
        .searchWorks(query)
        .timeout(const Duration(seconds: 10), onTimeout: () => const []),
  ).wait;
  return [
    for (final work in bangumi?.items ?? [])
      LocalPosterMatch(
        source: LocalPosterSource.bangumi,
        id: work.id,
        title: work.nameCn.isEmpty ? work.name : work.nameCn,
        aliases: [work.name, ...work.alias],
        year: int.tryParse(work.airDate.split('-').first),
        poster: work.images['large'] ?? work.images['common'] ?? '',
        summary: work.summary,
      ),
    for (final work in tmdb)
      LocalPosterMatch(
        source: LocalPosterSource.tmdb,
        id: work.tmdbId,
        title: work.title,
        year: work.year,
        series: work.isSeries,
        poster: work.posterUrl ?? '',
        summary: work.overview,
      ),
  ];
}

class LocalPosterCache {
  LocalPosterCache({
    String Function()? read,
    Future<void> Function(String)? write,
  }) : _write =
           write ??
           ((value) =>
               GStorage.putSetting(SettingsKeys.localPosterCacheJson, value)) {
    try {
      final raw =
          read?.call() ??
          GStorage.getSetting(SettingsKeys.localPosterCacheJson);
      final decoded = jsonDecode(raw ?? '');
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          try {
            _matches[localPosterCacheKey(entry.key as String)] =
                LocalPosterMatch.fromJson(entry.value as Map);
          } catch (_) {
            /* Ignore a damaged record. */
          }
        }
      }
    } catch (_) {
      /* Defaults to an empty cache. */
    }
  }
  final _matches = <String, LocalPosterMatch>{};
  final Future<void> Function(String) _write;
  final _writes = AsyncSerialQueue();

  LocalPosterMatch? get(String title) => _matches[localPosterCacheKey(title)];

  Future<void> set(String title, LocalPosterMatch match) =>
      _mutate((next) => next[localPosterCacheKey(title)] = match);
  Future<void> remove(String title) =>
      _mutate((next) => next.remove(localPosterCacheKey(title)));
  Future<void> clear() => _mutate((next) => next.clear());

  Future<void> _mutate(void Function(Map<String, LocalPosterMatch>) mutate) =>
      _writes.run(() async {
        final next = Map.of(_matches);
        mutate(next);
        await _write(
          jsonEncode(next.map((key, value) => MapEntry(key, value.toJson()))),
        );
        _matches
          ..clear()
          ..addAll(next);
      });
}

/// Queue automatic lookups for lazily built grid cards. A clear or manual
/// override invalidates any older automatic response before it can persist.
class LocalPosterScraper {
  LocalPosterScraper(this.cache, {this.search = searchLocalPosters});
  final LocalPosterCache cache;
  final Future<List<LocalPosterMatch>> Function(String) search;
  final _pending = <String, Future<LocalPosterMatch?>>{};
  final _blocked = <String>{};
  final _automatic = AsyncSerialQueue();
  int _epoch = 0;

  Future<LocalPosterMatch?> lookup(LocalPosterGroup group) =>
      _pending.putIfAbsent(group.key, () {
        final epoch = _epoch;
        bool valid() => epoch == _epoch && !_blocked.contains(group.key);
        return _automatic.run(() async {
          final cached = cache.get(group.key);
          if (cached != null || !valid()) return cached;
          try {
            final candidates = await search(group.title);
            if (!valid()) return cache.get(group.key);
            final match = chooseLocalPoster(
              group.title,
              candidates,
              episodic: group.episodes.any((e) => e.name.episode != null),
            );
            if (match != null) await cache.set(group.key, match);
            return match;
          } catch (_) {
            return cache.get(group.key);
          }
        });
      });

  Future<void> setManually(
    LocalPosterGroup group,
    LocalPosterMatch? match,
  ) async {
    _blocked.add(group.key);
    _pending.remove(group.key);
    if (match == null) {
      await cache.remove(group.key);
    } else {
      await cache.set(group.key, match);
    }
  }

  Future<void> clear(Iterable<LocalPosterGroup> groups) async {
    _epoch++;
    _pending.clear();
    _blocked.addAll(groups.map((group) => group.key));
    await cache.clear();
  }
}
