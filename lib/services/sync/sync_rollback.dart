import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/sync/zone_sync.dart';

/// Batch 297 (#25): sync version rollback for the
/// zone bundles (manga / novel / film).
///
/// Before a sync overwrites either side, the local
/// payload is snapshotted here (newest first, a few
/// versions per zone). Rolling back first snapshots
/// the current payload too, so a mistaken rollback
/// can itself be undone, then applies the chosen
/// version exactly and marks it for upload so the
/// next sync publishes the rollback instead of
/// downloading the server copy back over it.
///
/// History/collectibles sync is merge-based (event
/// logs / change sets) and intentionally out of
/// scope: there is no single overwritten version to
/// return to.

/// Why a snapshot was taken (stored as a stable code,
/// labelled in the UI).
abstract final class SyncSnapshotReason {
  static const String beforeSync = 'beforeSync';
  static const String beforeRollback = 'beforeRollback';
  static const String beforeConflictApply = 'beforeConflictApply';
}

class SyncSnapshot {
  final String zone;
  final int atMs;
  final String reason;
  final Map<String, String> payload;

  const SyncSnapshot({
    required this.zone,
    required this.atMs,
    required this.reason,
    required this.payload,
  });

  String get hash => ZoneSyncService.hashOfPayload(payload);

  Map<String, dynamic> toJson() => {
        'zone': zone,
        'at': atMs,
        'reason': reason,
        'payload': payload,
      };

  static SyncSnapshot? fromJson(dynamic json) {
    if (json is! Map || json['payload'] is! Map) return null;
    final zone = json['zone']?.toString() ?? '';
    if (!ZoneSyncService.zones.contains(zone)) return null;
    return SyncSnapshot(
      zone: zone,
      atMs: (json['at'] as num?)?.toInt() ?? 0,
      reason: json['reason']?.toString() ?? SyncSnapshotReason.beforeSync,
      payload: {
        for (final e in (json['payload'] as Map).entries)
          e.key.toString(): e.value?.toString() ?? '',
      },
    );
  }
}

/// Pure list maintenance: newest first, deduplicated
/// by content hash per zone (re-snapshotting identical
/// data only refreshes its timestamp), capped at
/// [maxPerZone] versions per zone.
List<SyncSnapshot> addSyncSnapshot(
  List<SyncSnapshot> existing,
  SyncSnapshot snapshot, {
  int maxPerZone = 3,
}) {
  final rest = [
    for (final s in existing)
      if (!(s.zone == snapshot.zone && s.hash == snapshot.hash)) s,
  ];
  final merged = [snapshot, ...rest]
    ..sort((a, b) => b.atMs.compareTo(a.atMs));
  final counts = <String, int>{};
  return [
    for (final s in merged)
      if ((counts[s.zone] = (counts[s.zone] ?? 0) + 1) <= maxPerZone) s,
  ];
}

abstract final class SyncRollbackStore {
  static List<SyncSnapshot> load() {
    try {
      final decoded =
          jsonDecode(GStorage.getSetting(SettingsKeys.syncRollbackJson));
      if (decoded is List) {
        return [
          for (final raw in decoded)
            ?SyncSnapshot.fromJson(raw),
        ]..sort((a, b) => b.atMs.compareTo(a.atMs));
      }
    } catch (_) {}
    return [];
  }

  static List<SyncSnapshot> forZone(String zone) =>
      [for (final s in load()) if (s.zone == zone) s];

  static Future<void> _save(List<SyncSnapshot> snapshots) {
    return GStorage.putSetting(
      SettingsKeys.syncRollbackJson,
      jsonEncode([for (final s in snapshots) s.toJson()]),
    );
  }

  /// Snapshots the zone's current local payload.
  /// [payload] may be passed when the caller already
  /// built it (the sync path does).
  static Future<void> snapshotCurrent(
    String zone, {
    required String reason,
    Map<String, String>? payload,
  }) async {
    final data = payload ?? await ZoneSyncService.buildPayload(zone);
    await _save(
      addSyncSnapshot(
        load(),
        SyncSnapshot(
          zone: zone,
          atMs: DateTime.now().millisecondsSinceEpoch,
          reason: reason,
          payload: data,
        ),
      ),
    );
  }

  /// Rolls [zone] back to [snapshot]: the current
  /// payload is snapshotted first (undo path), the
  /// snapshot is applied exactly, and the sync ledger
  /// is marked so the next sync uploads the rolled
  /// back data.
  static Future<void> rollback(SyncSnapshot snapshot) async {
    await snapshotCurrent(
      snapshot.zone,
      reason: SyncSnapshotReason.beforeRollback,
    );
    await ZoneSyncService.applyPayloadExact(snapshot.zone, snapshot.payload);
    await ZoneSyncService.markPendingUpload(snapshot.zone, snapshot.hash);
  }
}
