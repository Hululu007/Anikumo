import 'dart:async';
import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';

/// Batch 304 (#12): 流量用量统计 — per-day byte buckets
/// for the traffic the app's own HTTP layer can see:
/// API/site requests and offline downloads. Playback
/// streaming runs inside the media engine and image
/// loading inside the image cache, so neither is counted
/// here; the page says so plainly instead of guessing.
/// Buckets live only on this device.

enum TrafficKind { api, download }

class TrafficDay {
  const TrafficDay({
    required this.day,
    required this.apiBytes,
    required this.downloadBytes,
  });

  final DateTime day;
  final int apiBytes;
  final int downloadBytes;

  int get totalBytes => apiBytes + downloadBytes;
}

String trafficDayKey(DateTime day) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${day.year}-${two(day.month)}-${two(day.day)}';
}

/// Decodes the stored buckets; corrupt data reads as
/// empty rather than crashing the stats page.
Map<String, Map<String, int>> decodeTrafficBuckets(String raw) {
  if (raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    final result = <String, Map<String, int>>{};
    decoded.forEach((key, value) {
      if (value is! Map) return;
      result[key.toString()] = {
        for (final entry in value.entries)
          entry.key.toString(): (entry.value as num?)?.toInt() ?? 0,
      };
    });
    return result;
  } catch (_) {
    return {};
  }
}

/// Adds [bytes] to [kind]'s bucket for [now]'s day,
/// pruning buckets older than [keepDays]. Pure: returns
/// the next bucket map.
Map<String, Map<String, int>> addTrafficBytes(
  Map<String, Map<String, int>> buckets, {
  required TrafficKind kind,
  required int bytes,
  required DateTime now,
  int keepDays = 400,
}) {
  if (bytes <= 0) return buckets;
  final next = {
    for (final entry in buckets.entries) entry.key: {...entry.value},
  };
  final key = trafficDayKey(now);
  final day = next.putIfAbsent(key, () => {});
  day[kind.name] = (day[kind.name] ?? 0) + bytes;
  final cutoff = trafficDayKey(now.subtract(Duration(days: keepDays)));
  next.removeWhere((dayKey, _) => dayKey.compareTo(cutoff) < 0);
  return next;
}

/// The last [days] days ending at [now], oldest first,
/// zero-filled.
List<TrafficDay> trafficLastDays(
  Map<String, Map<String, int>> buckets, {
  required DateTime now,
  required int days,
}) {
  final today = DateTime(now.year, now.month, now.day);
  return [
    for (var i = days - 1; i >= 0; i--)
      () {
        final day = today.subtract(Duration(days: i));
        final bucket = buckets[trafficDayKey(day)] ?? const {};
        return TrafficDay(
          day: day,
          apiBytes: bucket[TrafficKind.api.name] ?? 0,
          downloadBytes: bucket[TrafficKind.download.name] ?? 0,
        );
      }(),
  ];
}

/// Bytes in the calendar month containing [now].
({int apiBytes, int downloadBytes}) trafficThisMonth(
  Map<String, Map<String, int>> buckets, {
  required DateTime now,
}) {
  final prefix =
      '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-';
  var api = 0;
  var download = 0;
  buckets.forEach((key, value) {
    if (!key.startsWith(prefix)) return;
    api += value[TrafficKind.api.name] ?? 0;
    download += value[TrafficKind.download.name] ?? 0;
  });
  return (apiBytes: api, downloadBytes: download);
}

/// Runtime recorder: accumulates in memory and flushes
/// to settings at most every few seconds so segment
/// downloads do not hammer the settings box.
abstract final class TrafficStats {
  static Map<String, Map<String, int>>? _buckets;
  static Timer? _flushTimer;
  static bool _dirty = false;

  static Map<String, Map<String, int>> load() {
    if (_buckets != null) return _buckets!;
    String raw;
    try {
      raw = GStorage.getSetting(SettingsKeys.trafficStatsJson);
    } catch (_) {
      raw = '';
    }
    return _buckets = decodeTrafficBuckets(raw);
  }

  static void record(TrafficKind kind, int bytes) {
    if (bytes <= 0) return;
    _buckets = addTrafficBytes(
      load(),
      kind: kind,
      bytes: bytes,
      now: DateTime.now(),
    );
    _dirty = true;
    _flushTimer ??= Timer(const Duration(seconds: 5), flush);
  }

  static void flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (!_dirty || _buckets == null) return;
    _dirty = false;
    unawaited(
      GStorage.putSetting(SettingsKeys.trafficStatsJson, jsonEncode(_buckets)),
    );
  }

  static Future<void> clear() async {
    _buckets = {};
    _dirty = false;
    _flushTimer?.cancel();
    _flushTimer = null;
    await GStorage.putSetting(SettingsKeys.trafficStatsJson, '');
  }
}
