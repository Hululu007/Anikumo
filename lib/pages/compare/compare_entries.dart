import 'package:flutter/material.dart';
import 'package:liuguang_core/liuguang_core.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/models/novel_item.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/pages/compare/compare_page.dart';
import 'package:anikumo/services/compare/work_compare.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/watch_history_lookup.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 305 (#23): assemble compare snapshots from
/// each zone's own model + local state. Fields a zone
/// does not have stay null/empty — the compare page
/// shows '—' rather than inventing values.
CompareEntry compareEntryForAnime(BangumiItem item) {
  final collect = GStorage.collectibles.get(item.id);
  final history = latestOnlineHistory(GStorage.histories.values, item.id);
  return CompareEntry(
    key: 'anime:${item.id}',
    zone: '动漫',
    title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
    coverUrl: item.images['large'] ?? item.images['common'] ?? '',
    score: item.ratingScore > 0 ? item.ratingScore : null,
    count: item.totalEpisodes > 0 ? item.totalEpisodes : null,
    countUnit: '集',
    date: item.airDate,
    tags: [for (final tag in item.tags.take(8)) tag.name],
    summary: item.summary,
    collectLabel: collect == null
        ? ''
        : CollectType.fromValue(collect.type).label,
    progressLabel: history == null || history.lastWatchEpisode <= 0
        ? ''
        : S.f('看到第 {} 集', [history.lastWatchEpisode]),
  );
}

CompareEntry compareEntryForManga(
  MangaItem manga, {
  required int chapterCount,
  required bool isFavorite,
  required String progressLabel,
}) {
  return CompareEntry(
    key: 'manga:${manga.storageKey}',
    zone: '漫画',
    title: manga.title,
    coverUrl: manga.coverUrl,
    count: chapterCount > 0 ? chapterCount : null,
    countUnit: '话',
    date: manga.year?.toString() ?? '',
    tags: manga.tags.take(8).toList(),
    summary: manga.description,
    collectLabel: isFavorite ? '已收藏' : '',
    progressLabel: progressLabel,
  );
}

CompareEntry compareEntryForNovel(
  NovelItem novel, {
  required int chapterCount,
  required bool isFavorite,
  required String progressLabel,
}) {
  return CompareEntry(
    key: 'novel:${novel.storageKey}',
    zone: '小说',
    title: novel.title,
    coverUrl: novel.coverUrl,
    count: chapterCount > 0 ? chapterCount : null,
    countUnit: '章',
    tags: [
      if (novel.kind.isNotEmpty) novel.kind,
      if (novel.wordCount.isNotEmpty) novel.wordCount,
    ],
    summary: novel.intro,
    collectLabel: isFavorite ? '已收藏' : '',
    progressLabel: progressLabel,
  );
}

CompareEntry compareEntryForFilm(
  MediaItem item, {
  required bool isFavorite,
  required String progressLabel,
  double? displayScore,
}) {
  final score =
      displayScore ?? (item.rating.score > 0 ? item.rating.score : null);
  return CompareEntry(
    key: 'film:${item.sourceId}:${item.id}',
    zone: '影视',
    title: item.title,
    coverUrl: item.artwork.poster ?? '',
    score: score,
    date: item.year?.toString() ?? '',
    tags: [for (final genre in item.genres.take(8)) genre.name],
    summary: item.overview,
    collectLabel: isFavorite ? '已收藏' : '',
    progressLabel: progressLabel,
  );
}

/// Add to the tray and tell the user, with a jump to
/// the compare page once at least two works are in.
void addToCompare(BuildContext context, CompareEntry entry) {
  final result = CompareTray.add(entry);
  final count = CompareTray.entries.length;
  switch (result) {
    case CompareAddResult.added:
      AnikumoDialog.showToast(
        message: S.f('已加入对比（{}/{}）', [count, CompareTray.capacity]),
        showActionButton: count >= 2,
        actionLabel: S.t('查看对比'),
        onActionPressed: () => openComparePage(context),
      );
    case CompareAddResult.alreadyIn:
      AnikumoDialog.showToast(
        message: S.t('已在对比中'),
        showActionButton: count >= 2,
        actionLabel: S.t('查看对比'),
        onActionPressed: () => openComparePage(context),
      );
    case CompareAddResult.full:
      AnikumoDialog.showToast(
        message: S.f('对比最多 {} 个，先移除一个', [CompareTray.capacity]),
        showActionButton: true,
        actionLabel: S.t('查看对比'),
        onActionPressed: () => openComparePage(context),
      );
  }
}

void openComparePage(BuildContext context) {
  Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const ComparePage()));
}
