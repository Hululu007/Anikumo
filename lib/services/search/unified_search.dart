import 'package:anikumo/services/manga/cross_media.dart';

/// Batch 293 (#13): pure layout/state logic for the
/// unified （全部） search page, split out so the grouping,
/// per-zone failure isolation and 查看全部 routing can be
/// unit-tested without widgets or backends.
///
/// The page itself reuses each zone's existing search API;
/// this file only decides how much of a zone's result list
/// the grouped view previews, what state a group renders,
/// and where its 查看全部 entry leads.

/// How many results one zone group previews in the
/// grouped （全部） view before 查看全部 takes over.
const int kUnifiedSearchSectionLimit = 12;

/// The zone groups of the grouped view, in display order.
const List<CrossSearchMode> kUnifiedSearchSections = [
  CrossSearchMode.anime,
  CrossSearchMode.manga,
  CrossSearchMode.novel,
  CrossSearchMode.film,
];

/// The preview slice of one group's results.
List<T> unifiedSectionPreview<T>(List<T> items) =>
    items.take(kUnifiedSearchSectionLimit).toList(growable: false);

/// Whether a group has more results than the preview
/// shows (so 查看全部 is worth offering). [hasMoreRemote]
/// covers paged backends (anime) whose next page has not
/// been fetched yet.
bool unifiedSectionHasMore(int totalCount, {bool hasMoreRemote = false}) =>
    totalCount > kUnifiedSearchSectionLimit || hasMoreRemote;

/// The mode 查看全部 switches to for [section]: the
/// section's own dedicated mode, which renders that
/// zone's full result list for the same keyword. The
/// grouped mode itself has no 查看全部 target.
CrossSearchMode? unifiedViewAllMode(CrossSearchMode section) =>
    section == CrossSearchMode.all ? null : section;

/// What one zone group renders in the grouped view.
enum UnifiedSectionStatus {
  /// Backend still answering, nothing landed yet.
  loading,

  /// Backend failed/timed out with nothing to show; the
  /// group offers its own retry and the other groups are
  /// unaffected.
  error,

  /// Backend answered with no results.
  empty,

  /// Results on screen (possibly still loading more, or
  /// partial results from before a later failure).
  ready,
}

/// Failure isolation rule: landed results always win — a
/// zone that produced partial results before failing (or
/// is still streaming more in) stays [UnifiedSectionStatus.ready]
/// instead of collapsing into an error/loading group.
UnifiedSectionStatus unifiedSectionStatus({
  required bool loading,
  required bool failed,
  required int count,
}) {
  if (count > 0) return UnifiedSectionStatus.ready;
  if (loading) return UnifiedSectionStatus.loading;
  if (failed) return UnifiedSectionStatus.error;
  return UnifiedSectionStatus.empty;
}
