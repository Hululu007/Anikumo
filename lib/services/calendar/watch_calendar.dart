import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/modules/history/history_module.dart';

/// Batch 304 (#9): 观影日历 aggregation — one month of
/// broadcast days （追番更新）, watched days (local history)
/// and download-completion days, all from local data.
/// Days with nothing stay empty; nothing is invented.

enum WatchCalendarKind { broadcast, watched, download }

class WatchCalendarEntry {
  const WatchCalendarEntry({
    required this.day,
    required this.kind,
    required this.title,
    required this.detail,
    this.bangumiId = 0,
  });

  /// Local midnight of the entry's day.
  final DateTime day;
  final WatchCalendarKind kind;
  final String title;

  /// Human detail rendered by the page (already localized
  /// by the caller for broadcast entries; watched/download
  /// details are plain episode markers the page wraps).
  final String detail;
  final int bangumiId;
}

/// A followed show's weekly broadcast slot.
typedef BroadcastSlot = ({int bangumiId, String title, int weekday});

DateTime _dayOf(DateTime time) => DateTime(time.year, time.month, time.day);

/// Builds the entries of one calendar month, keyed by day
/// (local midnight). [broadcasts] are the followed shows'
/// weekly slots (weekday 1 = Monday … 7 = Sunday); every
/// matching date of the month gets an update entry.
Map<DateTime, List<WatchCalendarEntry>> buildWatchCalendarMonth({
  required int year,
  required int month,
  required List<History> histories,
  required List<DownloadRecord> downloads,
  required List<BroadcastSlot> broadcasts,
}) {
  final result = <DateTime, List<WatchCalendarEntry>>{};
  void add(WatchCalendarEntry entry) =>
      result.putIfAbsent(entry.day, () => []).add(entry);
  bool inMonth(DateTime day) => day.year == year && day.month == month;

  // Broadcast update days.
  final daysInMonth = DateTime(year, month + 1, 0).day;
  for (final slot in broadcasts) {
    if (slot.weekday < 1 || slot.weekday > 7) continue;
    for (var d = 1; d <= daysInMonth; d++) {
      final day = DateTime(year, month, d);
      if (day.weekday != slot.weekday) continue;
      add(
        WatchCalendarEntry(
          day: day,
          kind: WatchCalendarKind.broadcast,
          title: slot.title,
          detail: '',
          bangumiId: slot.bangumiId,
        ),
      );
    }
  }

  // Watched days: one entry per show per day, noting the
  // furthest episode touched that day.
  for (final history in histories) {
    final byDay = <DateTime, int>{};
    for (final progress in history.progresses.values) {
      final updated = DateTime.fromMillisecondsSinceEpoch(
        progress.effectiveUpdatedAtMs(history.lastWatchTime),
      );
      final day = _dayOf(updated);
      if (!inMonth(day)) continue;
      final current = byDay[day] ?? 0;
      if (progress.episode > current) byDay[day] = progress.episode;
    }
    final title = history.bangumiItem.nameCn.isNotEmpty
        ? history.bangumiItem.nameCn
        : history.bangumiItem.name;
    byDay.forEach((day, episode) {
      add(
        WatchCalendarEntry(
          day: day,
          kind: WatchCalendarKind.watched,
          title: title,
          detail: '$episode',
          bangumiId: history.bangumiItem.id,
        ),
      );
    });
  }

  // Download completion days.
  for (final record in downloads) {
    for (final episode in record.episodes.values) {
      final completedAt = episode.completedAt;
      if (completedAt == null) continue;
      final day = _dayOf(completedAt);
      if (!inMonth(day)) continue;
      add(
        WatchCalendarEntry(
          day: day,
          kind: WatchCalendarKind.download,
          title: record.bangumiName,
          detail: episode.episodeName.isNotEmpty
              ? episode.episodeName
              : '${episode.episodeNumber}',
          bangumiId: record.bangumiId,
        ),
      );
    }
  }

  // Stable order inside a day: updates, watched, downloads.
  for (final entries in result.values) {
    entries.sort((a, b) {
      final byKind = a.kind.index.compareTo(b.kind.index);
      return byKind != 0 ? byKind : a.title.compareTo(b.title);
    });
  }
  return result;
}
