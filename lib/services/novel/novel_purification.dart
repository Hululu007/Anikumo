import 'dart:convert';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';

class NovelPurificationRule {
  const NovelPurificationRule({
    required this.id,
    required this.pattern,
    this.regex = false,
    this.enabled = true,
    this.builtIn = false,
  });

  final String id;
  final String pattern;
  final bool regex;
  final bool enabled;
  final bool builtIn;

  /// Null means valid. Validate even disabled rules before saving.
  String? get validationError {
    if (pattern.trim().isEmpty) return 'empty';
    if (regex) {
      try {
        RegExp(pattern, multiLine: true);
      } on FormatException {
        return 'regex';
      }
    }
    return null;
  }

  NovelPurificationRule withEnabled(bool value) => NovelPurificationRule(
    id: id,
    pattern: pattern,
    regex: regex,
    enabled: value,
    builtIn: builtIn,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'pattern': pattern,
    'regex': regex,
    'enabled': enabled,
  };
}

/// Display text plus UTF-16 offsets into the unmodified source paragraph.
/// Highlights remain anchored to source positions when rules are toggled.
class NovelPurifiedText {
  const NovelPurifiedText(this.text, this.sourceOffsets);
  final String text;
  final List<int> sourceOffsets;

  ({int start, int end})? sourceRange(int start, int end) {
    if (start < 0 || end > text.length || start >= end) return null;
    return (start: sourceOffsets[start], end: sourceOffsets[end - 1] + 1);
  }
}

abstract final class NovelPurification {
  // Conservative whole-line advertisements; do not remove ordinary prose.
  static const builtIns = [
    NovelPurificationRule(
      id: 'ad-url',
      builtIn: true,
      regex: true,
      pattern: r'^\s*(?:本章未完，请点击下一页继续阅读|请收藏本站)[^\n]*$',
    ),
    NovelPurificationRule(
      id: 'ad-app',
      builtIn: true,
      regex: true,
      pattern: r'^\s*(?:下载本书最新章节|手机用户请浏览)[^\n]*$',
    ),
    NovelPurificationRule(
      id: 'ad-vote',
      builtIn: true,
      regex: true,
      pattern: r'^\s*天才一秒记住本站地址[^\n]*$',
    ),
  ];

  static List<NovelPurificationRule> decode(String raw) {
    final saved = <NovelPurificationRule>[];
    try {
      final data = jsonDecode(raw);
      if (data is List) {
        for (final entry in data) {
          if (entry is! Map ||
              entry['id'] is! String ||
              entry['pattern'] is! String) {
            continue;
          }
          final rule = NovelPurificationRule(
            id: entry['id'],
            pattern: entry['pattern'],
            regex: entry['regex'] == true,
            enabled: entry['enabled'] != false,
          );
          if (rule.validationError == null &&
              !saved.any((r) => r.id == rule.id)) {
            saved.add(rule);
          }
        }
      }
    } catch (_) {
      /* Missing/corrupt preferences use defaults. */
    }
    return [
      for (final rule in builtIns)
        rule.withEnabled(
          saved.where((r) => r.id == rule.id).firstOrNull?.enabled ?? true,
        ),
      ...saved.where((r) => !builtIns.any((b) => b.id == r.id)),
    ];
  }

  static String encode(List<NovelPurificationRule> rules) {
    if (rules.any((r) => r.validationError != null)) {
      throw const FormatException('Invalid purification rule');
    }
    return jsonEncode([for (final rule in rules) rule.toJson()]);
  }

  static List<NovelPurificationRule> load() =>
      decode(readSettingOrDefault(SettingsKeys.novelPurificationRulesJson));

  static Future<void> save(List<NovelPurificationRule> rules) =>
      GStorage.putSetting(
        SettingsKeys.novelPurificationRulesJson,
        encode(rules),
      );

  static NovelPurifiedText apply(
    String source,
    List<NovelPurificationRule> rules,
  ) {
    var text = source;
    var offsets = List<int>.generate(source.length, (i) => i);
    for (final rule in rules) {
      if (!rule.enabled || rule.validationError != null) continue;
      final Pattern pattern = rule.regex
          ? RegExp(rule.pattern, multiLine: true)
          : rule.pattern;
      final matches = pattern.allMatches(text).where((m) => m.end > m.start);
      final out = StringBuffer();
      final kept = <int>[];
      var cursor = 0;
      for (final match in matches) {
        out.write(text.substring(cursor, match.start));
        kept.addAll(offsets.getRange(cursor, match.start));
        cursor = match.end;
      }
      out.write(text.substring(cursor));
      kept.addAll(offsets.getRange(cursor, offsets.length));
      text = out.toString();
      offsets = kept;
    }
    return NovelPurifiedText(text, offsets);
  }
}
