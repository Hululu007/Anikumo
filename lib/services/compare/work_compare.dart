/// Batch 305 (#23): cross-zone work comparison.
///
/// Entries are plain snapshots assembled at the detail
/// page / search result that offered them — the tray
/// holds at most [CompareTray.capacity], in memory
/// only (a comparison is a momentary decision aid, not
/// a collection). Missing fields stay missing: the
/// page renders '—', never an invented value.
class CompareEntry {
  /// Stable identity within the tray, zone-prefixed by
  /// the caller ('anime:123', 'manga:src:id', ...).
  final String key;

  /// Zone label source string （动漫/漫画/小说/影视）.
  final String zone;
  final String title;
  final String coverUrl;

  /// 0-10 score, null when the zone has none.
  final double? score;

  /// Episode/chapter count, null when unknown.
  final int? count;

  /// Count unit source string （集/话/章）, '' when n/a.
  final String countUnit;

  /// Air / publish date text, '' when unknown.
  final String date;
  final List<String> tags;
  final String summary;

  /// Collection state label, '' when not collected /
  /// not applicable.
  final String collectLabel;

  /// Watched/read progress label, '' when none.
  final String progressLabel;

  const CompareEntry({
    required this.key,
    required this.zone,
    required this.title,
    this.coverUrl = '',
    this.score,
    this.count,
    this.countUnit = '',
    this.date = '',
    this.tags = const [],
    this.summary = '',
    this.collectLabel = '',
    this.progressLabel = '',
  });
}

enum CompareAddResult { added, alreadyIn, full }

abstract final class CompareTray {
  static const int capacity = 3;
  static final List<CompareEntry> _entries = [];

  static List<CompareEntry> get entries => List.unmodifiable(_entries);

  static bool contains(String key) => _entries.any((e) => e.key == key);

  static CompareAddResult add(CompareEntry entry) {
    if (contains(entry.key)) return CompareAddResult.alreadyIn;
    if (_entries.length >= capacity) return CompareAddResult.full;
    _entries.add(entry);
    return CompareAddResult.added;
  }

  static void remove(String key) => _entries.removeWhere((e) => e.key == key);

  static void clear() => _entries.clear();
}

/// Index of the highest score, or -1 when fewer than
/// two entries carry one (a lone score is not a win).
/// Ties go to the first.
int bestScoreIndex(List<CompareEntry> entries) {
  var best = -1;
  var scored = 0;
  for (var i = 0; i < entries.length; i++) {
    final score = entries[i].score;
    if (score == null) continue;
    scored++;
    if (best < 0 || score > entries[best].score!) best = i;
  }
  return scored >= 2 ? best : -1;
}

/// Index of the largest episode/chapter count, same
/// rules as [bestScoreIndex].
int largestCountIndex(List<CompareEntry> entries) {
  var best = -1;
  var counted = 0;
  for (var i = 0; i < entries.length; i++) {
    final count = entries[i].count;
    if (count == null) continue;
    counted++;
    if (best < 0 || count > entries[best].count!) best = i;
  }
  return counted >= 2 ? best : -1;
}
