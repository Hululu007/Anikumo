import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/network/traffic_stats.dart' show trafficDayKey;

/// Batch 304 (#22): 每周观影报告 — this week (Monday to
/// Sunday) against last week, from local history plus the
/// manga/novel per-day reading-second buckets. Chapter
/// counts are cumulative-only in those stores, so the
/// reading side reports time, honestly labelled.

class WeeklyReport {
  const WeeklyReport({
    required this.weekStart,
    required this.episodes,
    required this.minutes,
    required this.activeDays,
    required this.topTitle,
    required this.busiestHour,
    required this.mangaSeconds,
    required this.novelSeconds,
    required this.lastWeekEpisodes,
    required this.lastWeekMinutes,
  });

  /// Monday (local midnight) of the reported week.
  final DateTime weekStart;
  final int episodes;
  final int minutes;
  final int activeDays;

  /// Most-watched show this week, '' when no viewing.
  final String topTitle;

  /// Hour of day (0-23) with most episode activity, -1
  /// when no viewing.
  final int busiestHour;
  final int mangaSeconds;
  final int novelSeconds;
  final int lastWeekEpisodes;
  final int lastWeekMinutes;

  bool get isEmpty => episodes == 0 && mangaSeconds == 0 && novelSeconds == 0;

  int get episodesDelta => episodes - lastWeekEpisodes;
  int get minutesDelta => minutes - lastWeekMinutes;
}

DateTime weekStartOf(DateTime day) {
  final date = DateTime(day.year, day.month, day.day);
  return date.subtract(Duration(days: date.weekday - 1));
}

int _secondsInWeek(Map<String, int> secondsByDay, DateTime weekStart) {
  var total = 0;
  for (var i = 0; i < 7; i++) {
    total += secondsByDay[trafficDayKey(weekStart.add(Duration(days: i)))] ?? 0;
  }
  return total;
}

WeeklyReport computeWeeklyReport(
  List<History> histories, {
  required DateTime now,
  Map<String, int> mangaSecondsByDay = const {},
  Map<String, int> novelSecondsByDay = const {},
}) {
  final start = weekStartOf(now);
  final end = start.add(const Duration(days: 7));
  final lastStart = start.subtract(const Duration(days: 7));

  var episodes = 0;
  var minutes = 0;
  var lastEpisodes = 0;
  var lastMinutes = 0;
  final days = <DateTime>{};
  final titleMinutes = <String, int>{};
  final hourCounts = List<int>.filled(24, 0);

  for (final history in histories) {
    final title = history.bangumiItem.nameCn.isNotEmpty
        ? history.bangumiItem.nameCn
        : history.bangumiItem.name;
    for (final progress in history.progresses.values) {
      final updated = DateTime.fromMillisecondsSinceEpoch(
        progress.effectiveUpdatedAtMs(history.lastWatchTime),
      );
      if (!updated.isBefore(start) && updated.isBefore(end)) {
        episodes += 1;
        minutes += progress.progress.inMinutes;
        days.add(DateTime(updated.year, updated.month, updated.day));
        titleMinutes[title] =
            (titleMinutes[title] ?? 0) + progress.progress.inMinutes;
        hourCounts[updated.hour] += 1;
      } else if (!updated.isBefore(lastStart) && updated.isBefore(start)) {
        lastEpisodes += 1;
        lastMinutes += progress.progress.inMinutes;
      }
    }
  }

  var topTitle = '';
  var topMinutes = -1;
  titleMinutes.forEach((title, value) {
    if (value > topMinutes) {
      topMinutes = value;
      topTitle = title;
    }
  });
  var busiestHour = -1;
  var bestHourCount = 0;
  for (var hour = 0; hour < 24; hour++) {
    if (hourCounts[hour] > bestHourCount) {
      bestHourCount = hourCounts[hour];
      busiestHour = hour;
    }
  }

  return WeeklyReport(
    weekStart: start,
    episodes: episodes,
    minutes: minutes,
    activeDays: days.length,
    topTitle: topTitle,
    busiestHour: busiestHour,
    mangaSeconds: _secondsInWeek(mangaSecondsByDay, start),
    novelSeconds: _secondsInWeek(novelSecondsByDay, start),
    lastWeekEpisodes: lastEpisodes,
    lastWeekMinutes: lastMinutes,
  );
}
