import 'package:anikumo/modules/danmaku/danmaku_module.dart';

/// Batch 304 (#10): 弹幕词云 — lightweight term frequency
/// over the current episode's loaded danmaku. Chinese text
/// is segmented by character bigrams (no dictionary, no
/// heavy dependency); latin/digit runs count as whole
/// words. Pure functions so the counting is unit-testable.

class DanmakuWordCount {
  const DanmakuWordCount({
    required this.word,
    required this.count,
    required this.firstTime,
  });

  final String word;
  final int count;

  /// Earliest playback second a danmaku containing [word]
  /// appears at — the tap-to-jump target.
  final double firstTime;
}

bool _isCjk(int rune) =>
    (rune >= 0x4E00 && rune <= 0x9FFF) ||
    (rune >= 0x3400 && rune <= 0x4DBF) ||
    (rune >= 0x3040 && rune <= 0x30FF) || // kana
    (rune >= 0xAC00 && rune <= 0xD7AF); // hangul

bool _isWordRune(int rune) =>
    (rune >= 0x30 && rune <= 0x39) || // digits
    (rune >= 0x41 && rune <= 0x5A) ||
    (rune >= 0x61 && rune <= 0x7A);

/// Terms of one danmaku message: CJK runs become bigrams
/// (a lone CJK character counts as itself), latin/digit
/// runs become one lower-cased word each.
List<String> danmakuTerms(String message) {
  final terms = <String>[];
  final runes = message.runes.toList();
  var i = 0;
  while (i < runes.length) {
    final rune = runes[i];
    if (_isCjk(rune)) {
      var j = i;
      while (j < runes.length && _isCjk(runes[j])) {
        j++;
      }
      if (j - i == 1) {
        terms.add(String.fromCharCode(rune));
      } else {
        for (var k = i; k + 1 < j; k++) {
          terms.add(String.fromCharCodes([runes[k], runes[k + 1]]));
        }
      }
      i = j;
    } else if (_isWordRune(rune)) {
      var j = i;
      while (j < runes.length && _isWordRune(runes[j])) {
        j++;
      }
      final word = String.fromCharCodes(runes.sublist(i, j)).toLowerCase();
      // Pure numbers （集数/时间刷屏） carry no cloud value.
      if (word.length >= 2 && int.tryParse(word) == null) {
        terms.add(word);
      }
      i = j;
    } else {
      i++;
    }
  }
  return terms;
}

/// Top [limit] terms across [entries], most frequent
/// first. A term counts once per danmaku message, so one
/// spammed line cannot dominate the cloud.
List<DanmakuWordCount> danmakuWordCloud(
  Iterable<DanmakuEntry> entries, {
  int limit = 60,
}) {
  final counts = <String, int>{};
  final firstTimes = <String, double>{};
  for (final entry in entries) {
    for (final term in danmakuTerms(entry.message).toSet()) {
      counts[term] = (counts[term] ?? 0) + 1;
      final current = firstTimes[term];
      if (current == null || entry.time < current) {
        firstTimes[term] = entry.time;
      }
    }
  }
  final words =
      [
        for (final e in counts.entries)
          DanmakuWordCount(
            word: e.key,
            count: e.value,
            firstTime: firstTimes[e.key] ?? 0,
          ),
      ]..sort((a, b) {
        final byCount = b.count.compareTo(a.count);
        return byCount != 0 ? byCount : a.word.compareTo(b.word);
      });
  return words.length <= limit ? words : words.sublist(0, limit);
}

/// Entries whose message contains [word], in time order —
/// the filtered list behind a cloud tap.
List<DanmakuEntry> danmakuContaining(
  Iterable<DanmakuEntry> entries,
  String word,
) {
  if (word.isEmpty) return const [];
  final needle = word.toLowerCase();
  final result =
      entries
          .where((entry) => entry.message.toLowerCase().contains(needle))
          .toList()
        ..sort((a, b) => a.time.compareTo(b.time));
  return result;
}
