import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 303 (#5): 前情提要 — a recap of what the viewer
/// has already seen, before starting the next episode.
///
/// The app ships no built-in AI channel (the B278 machine
/// translation is on-device ML Kit, translation only), so
/// generation has two honest lanes:
/// - the user configures their own OpenAI-compatible
///   endpoint (address / key / model in the recap sheet)
///   and the recap is AI-written from the subject summary
///   plus the watched episodes' titles;
/// - otherwise a local composition of the same material,
///   labelled 非 AI 生成 in the UI — never dressed up as AI.
///
/// Spoiler boundary: only episodes at or before the
/// watched count ever enter the prompt or the local text.

class RecapEpisode {
  const RecapEpisode({required this.episode, required this.name});

  final num episode;
  final String name;
}

class RecapInput {
  const RecapInput({
    required this.subjectId,
    required this.title,
    required this.summary,
    required this.watchedEpisodes,
    required this.episodes,
  });

  final int subjectId;
  final String title;
  final String summary;

  /// Highest episode number the viewer has watched
  /// (0 = not started).
  final int watchedEpisodes;
  final List<RecapEpisode> episodes;
}

class RecapResult {
  const RecapResult({required this.text, required this.aiGenerated});

  final String text;
  final bool aiGenerated;
}

/// Episodes the recap may mention: watched ones only,
/// ascending. Pure.
List<RecapEpisode> recapVisibleEpisodes(RecapInput input) {
  final visible = [
    for (final e in input.episodes)
      if (e.episode > 0 && e.episode <= input.watchedEpisodes) e,
  ]..sort((a, b) => a.episode.compareTo(b.episode));
  return visible;
}

/// Cache key per subject + watched count: watching one
/// more episode produces a fresh recap. Pure.
String recapCacheKey(int subjectId, int watchedEpisodes) =>
    '$subjectId:$watchedEpisodes';

String _episodeLabel(num episode) =>
    episode == episode.roundToDouble()
        ? S.f('第{}集', [episode.toInt()])
        : S.f('第{}集', [episode]);

/// The local (non-AI) composition: subject summary plus
/// the watched episode titles, nothing invented. Pure.
String buildLocalRecap(RecapInput input) {
  final buffer = StringBuffer();
  if (input.watchedEpisodes <= 0) {
    buffer.writeln(S.t('你还没有开始看这部作品，没有前情可回顾。'));
    if (input.summary.trim().isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(S.t('作品简介'))
        ..write(input.summary.trim());
    }
    return buffer.toString().trim();
  }
  buffer.writeln(
    S.f('你已经看到{}。', [_episodeLabel(input.watchedEpisodes)]),
  );
  final visible = recapVisibleEpisodes(input);
  final titled = [
    for (final e in visible)
      if (e.name.trim().isNotEmpty) e,
  ];
  if (titled.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln(S.t('已看集数标题'));
    for (final e in titled) {
      buffer.writeln('${_episodeLabel(e.episode)} ${e.name.trim()}');
    }
  }
  if (input.summary.trim().isNotEmpty) {
    buffer
      ..writeln()
      ..writeln(S.t('作品简介'))
      ..write(input.summary.trim());
  }
  return buffer.toString().trim();
}

/// The AI prompt: same spoiler-bounded material, asking
/// for a short recap of the watched part only. Pure.
String buildRecapPrompt(RecapInput input) {
  final visible = recapVisibleEpisodes(input);
  final lines = <String>[
    '请为动画《${input.title}》写一段简短的前情提要，帮助观众衔接下一集。',
    '观众已经看到第 ${input.watchedEpisodes} 集。只回顾已看部分，'
        '不要剧透后面的剧情，不要编造没有依据的情节。',
    if (input.summary.trim().isNotEmpty) '作品简介：${input.summary.trim()}',
    if (visible.isNotEmpty)
      '已看集数标题：${[
        for (final e in visible)
          '第${e.episode}集${e.name.trim().isEmpty ? '' : ' ${e.name.trim()}'}',
      ].join('；')}',
    '用中文写，300 字以内，分段自然，不要加标题。',
  ];
  return lines.join('\n');
}

/// Extracts the assistant text from an OpenAI-compatible
/// chat-completions payload; null on any other shape.
/// Pure.
String? parseRecapAiResponse(dynamic data) {
  if (data is! Map) return null;
  final choices = data['choices'];
  if (choices is! List || choices.isEmpty) return null;
  final first = choices.first;
  if (first is! Map) return null;
  final message = first['message'];
  if (message is! Map) return null;
  final content = message['content'];
  if (content is! String || content.trim().isEmpty) return null;
  return content.trim();
}

abstract final class EpisodeRecapService {
  static bool get aiConfigured =>
      readSettingOrDefault(SettingsKeys.aiRecapEndpoint).trim().isNotEmpty &&
      readSettingOrDefault(SettingsKeys.aiRecapModel).trim().isNotEmpty;

  static Map<String, dynamic> _decodeCache(String raw) {
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return {};
  }

  static RecapResult? cached(int subjectId, int watchedEpisodes) {
    final cache = _decodeCache(
      readSettingOrDefault(SettingsKeys.episodeRecapCacheJson),
    );
    final entry = cache[recapCacheKey(subjectId, watchedEpisodes)];
    if (entry is! Map) return null;
    final text = entry['t']?.toString() ?? '';
    if (text.isEmpty) return null;
    return RecapResult(text: text, aiGenerated: entry['ai'] == true);
  }

  static Future<void> _saveCache(
    RecapInput input,
    RecapResult result,
  ) async {
    try {
      final cache = _decodeCache(
        readSettingOrDefault(SettingsKeys.episodeRecapCacheJson),
      );
      cache[recapCacheKey(input.subjectId, input.watchedEpisodes)] = {
        't': result.text,
        'ai': result.aiGenerated,
      };
      // Bound the cache: drop oldest-inserted entries.
      while (cache.length > 60) {
        cache.remove(cache.keys.first);
      }
      await GStorage.putSetting(
        SettingsKeys.episodeRecapCacheJson,
        jsonEncode(cache),
      );
    } catch (_) {}
  }

  /// Cache first (unless [force]), then the configured AI
  /// endpoint, then the labelled local composition. AI
  /// failure degrades to local instead of erroring.
  static Future<RecapResult> generate(
    RecapInput input, {
    bool force = false,
  }) async {
    if (!force) {
      final hit = cached(input.subjectId, input.watchedEpisodes);
      if (hit != null) return hit;
    }
    RecapResult? result;
    if (aiConfigured && input.watchedEpisodes > 0) {
      final text = await _aiGenerate(input);
      if (text != null) {
        result = RecapResult(text: text, aiGenerated: true);
      }
    }
    result ??= RecapResult(
      text: buildLocalRecap(input),
      aiGenerated: false,
    );
    await _saveCache(input, result);
    return result;
  }

  static Future<String?> _aiGenerate(RecapInput input) async {
    final endpoint =
        readSettingOrDefault(SettingsKeys.aiRecapEndpoint).trim();
    final apiKey = readSettingOrDefault(SettingsKeys.aiRecapApiKey).trim();
    final model = readSettingOrDefault(SettingsKeys.aiRecapModel).trim();
    final base = endpoint.endsWith('/')
        ? endpoint.substring(0, endpoint.length - 1)
        : endpoint;
    try {
      final response = await Dio().post<dynamic>(
        '$base/chat/completions',
        data: {
          'model': model,
          'messages': [
            {'role': 'user', 'content': buildRecapPrompt(input)},
          ],
        },
        options: Options(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 60),
          headers: {
            if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
          },
        ),
      );
      return parseRecapAiResponse(response.data);
    } catch (_) {
      return null;
    }
  }
}
