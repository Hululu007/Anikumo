import 'dart:math';
import '../../modules/bangumi/bangumi_item.dart';
import '../../modules/collect/collect_module.dart';

abstract final class RandomRecommendation {
  /// Deduplicated union, with an extra ticket for each want-to-watch title.
  /// This favours the backlog without making the popular pool unreachable.
  static List<BangumiItem> pool(
    Iterable<CollectedBangumi> collected,
    Iterable<BangumiItem> popular,
  ) {
    final byId = <int, BangumiItem>{};
    final wanted = <int>{};
    for (final entry in collected) {
      if (entry.bangumiItem.id <= 0) continue;
      byId[entry.bangumiItem.id] = entry.bangumiItem;
      if (entry.type == 2) wanted.add(entry.bangumiItem.id);
    }
    for (final item in popular) {
      if (item.id > 0) byId.putIfAbsent(item.id, () => item);
    }
    return [...byId.values, for (final id in wanted) byId[id]!];
  }

  static BangumiItem? pick(
    List<BangumiItem> pool, {
    int? previousId,
    Random? random,
  }) {
    final alternatives = pool.where((e) => e.id != previousId).toList();
    final candidates = alternatives.isEmpty ? pool : alternatives;
    return candidates.isEmpty
        ? null
        : candidates[(random ?? Random()).nextInt(candidates.length)];
  }
}
