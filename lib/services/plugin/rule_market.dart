import 'package:anikumo/services/plugin/rule_repository.dart';

/// Batch 303 (#6): the rule market — known rule
/// repositories the user can load with one tap instead of
/// hunting down an address. Only addresses are built in,
/// never rule content; loading goes through the existing
/// repository import flow, and failures surface through
/// the B302 three-way error classification.
///
/// Both presets are real, verified repositories whose
/// root carries the catalog index.json:
/// - Predidit/KazumiRules, the upstream rule repository.
/// - AzlmZ-del/Kazumi-Plus-Rules, a community repository
///   in the same catalog format.
class RuleMarketPreset {
  const RuleMarketPreset({
    required this.name,
    required this.description,
    required this.address,
  });

  final String name;

  /// Chinese source string, translated at display time.
  final String description;

  /// Repository address in any form [RuleRepository]
  /// accepts (GitHub page or raw directory).
  final String address;

  /// Normalized catalog base, or null if the preset
  /// address ever stops parsing (it should not).
  String? get base => RuleRepository.normalizeBase(address);
}

const List<RuleMarketPreset> kRuleMarketPresets = [
  RuleMarketPreset(
    name: 'KazumiRules',
    description: '上游规则仓库，社区维护的规则合集',
    address: 'https://github.com/Predidit/KazumiRules',
  ),
  RuleMarketPreset(
    name: 'Kazumi-Plus-Rules',
    description: '社区规则仓库，个人维护的规则合集',
    address: 'https://raw.githubusercontent.com/AzlmZ-del/Kazumi-Plus-Rules/main/',
  ),
];

/// Display metadata for one market repository, derived
/// from its fetched catalog: rule count and the newest
/// rule update time the catalog carries.
class RuleMarketMeta {
  const RuleMarketMeta({required this.ruleCount, required this.latestUpdate});

  final int ruleCount;

  /// Epoch seconds of the newest rule, 0 when the
  /// catalog carries no timestamps.
  final int latestUpdate;
}

/// Pure: folds a catalog into market metadata.
RuleMarketMeta ruleMarketMetaOf(RuleCatalog catalog) {
  var latest = 0;
  for (final item in catalog.items) {
    if (item.lastUpdate > latest) latest = item.lastUpdate;
  }
  return RuleMarketMeta(
    ruleCount: catalog.items.length,
    latestUpdate: latest,
  );
}

/// Pure: 'YYYY-MM-DD' for an epoch-seconds stamp, '' for
/// none. Local time, matching how rule dates read.
String ruleMarketDateLabel(int epochSeconds) {
  if (epochSeconds <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}
