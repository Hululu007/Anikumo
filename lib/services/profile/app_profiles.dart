import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Batch 306 (#15): local multi-profile switching for
/// shared devices.
///
/// Isolation model: every Hive box name gets a profile
/// suffix. The default profile keeps the legacy box
/// names exactly (`collectibles`, `setting`, ...), so
/// existing data is untouched and zero-loss. A new
/// profile `p-id` opens `collectibles_p-id`,
/// `setting_p-id`, `liuguang-table_p-id` and so
/// on — favorites, history, follows, reading progress
/// and settings all live in those boxes (manga/novel
/// libraries are JSON inside the setting box), so each
/// profile is fully independent.
///
/// The registry itself (profile list + active id) is a
/// small JSON file in the app-support directory, read
/// before Hive opens. Switching therefore takes effect
/// on next launch; the UI says so and offers to restart
/// the app immediately (the switcher writes the
/// registry, then the app exits so the next cold start
/// opens the other profile's boxes — no half-switched
/// state is possible).

/// One local profile.
class AppProfile {
  const AppProfile({
    required this.id,
    required this.name,
    required this.colorValue,
  });

  /// 'default' for the legacy profile, else a p-prefixed timestamp id.
  final String id;
  final String name;

  /// Avatar color (ARGB).
  final int colorValue;

  bool get isDefault => id == AppProfiles.defaultId;

  /// Hive box-name suffix for this profile: empty for
  /// the default profile (legacy names), `_p<id>`
  /// otherwise.
  String get boxSuffix => isDefault ? '' : '_$id';

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'color': colorValue,
  };

  static AppProfile? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.isEmpty || name is! String) return null;
    return AppProfile(
      id: id,
      name: name,
      colorValue: json['color'] is int ? json['color'] as int : 0xFFDCBFA0,
    );
  }
}

/// Pure registry codec + box-name derivation, split out
/// for unit tests.
abstract final class ProfileRegistry {
  static const String defaultId = 'default';

  static String boxName(String base, String profileId) =>
      profileId == defaultId ? base : '${base}_$profileId';

  static ({List<AppProfile> profiles, String activeId}) decode(
    String? raw, {
    required String defaultName,
  }) {
    final fallback = (
      profiles: [
        AppProfile(id: defaultId, name: defaultName, colorValue: 0xFFDCBFA0),
      ],
      activeId: defaultId,
    );
    if (raw == null || raw.isEmpty) return fallback;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return fallback;
      final profiles = <AppProfile>[
        for (final entry in (json['profiles'] as List? ?? const []))
          ?AppProfile.fromJson(entry),
      ];
      if (!profiles.any((p) => p.isDefault)) {
        profiles.insert(0, fallback.profiles.first);
      }
      var activeId = json['activeId'];
      if (activeId is! String || !profiles.any((p) => p.id == activeId)) {
        activeId = defaultId;
      }
      return (profiles: profiles, activeId: activeId);
    } catch (_) {
      return fallback;
    }
  }

  static String encode(List<AppProfile> profiles, String activeId) =>
      jsonEncode({
        'profiles': [for (final p in profiles) p.toJson()],
        'activeId': activeId,
      });
}

/// Runtime profile state, loaded once at startup
/// (before Hive) by [AppProfiles.load].
abstract final class AppProfiles {
  static const String defaultId = ProfileRegistry.defaultId;

  static List<AppProfile> _profiles = const [
    AppProfile(id: defaultId, name: '', colorValue: 0xFFDCBFA0),
  ];
  static String _activeId = defaultId;
  static String? _registryPath;

  static List<AppProfile> get profiles => List.unmodifiable(_profiles);
  static String get activeId => _activeId;
  static AppProfile get active => _profiles.firstWhere(
    (p) => p.id == _activeId,
    orElse: () => _profiles.first,
  );

  /// Box-name suffix for the active profile.
  static String get boxSuffix => active.boxSuffix;

  /// Derives the active profile's box name for [base].
  static String boxName(String base) =>
      ProfileRegistry.boxName(base, _activeId);

  /// Loads the registry. Must run before Hive boxes
  /// open. [defaultName] labels the legacy profile.
  static Future<void> load({required String defaultName}) async {
    try {
      final dir = await getApplicationSupportDirectory();
      _registryPath = '${dir.path}/profiles.json';
      final file = File(_registryPath!);
      final raw = await file.exists() ? await file.readAsString() : null;
      final decoded = ProfileRegistry.decode(raw, defaultName: defaultName);
      _profiles = decoded.profiles;
      _activeId = decoded.activeId;
    } catch (_) {
      _profiles = [
        AppProfile(id: defaultId, name: defaultName, colorValue: 0xFFDCBFA0),
      ];
      _activeId = defaultId;
    }
  }

  static Future<void> _save() async {
    final path = _registryPath;
    if (path == null) return;
    await File(
      path,
    ).writeAsString(ProfileRegistry.encode(_profiles, _activeId));
  }

  /// Creates a profile (does not switch to it).
  static Future<AppProfile> create(String name, int colorValue) async {
    final profile = AppProfile(
      id: 'p${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim(),
      colorValue: colorValue,
    );
    _profiles = [..._profiles, profile];
    await _save();
    return profile;
  }

  /// Marks [id] active for the next launch. The caller
  /// restarts the app; boxes already open in this
  /// process keep serving the old profile until then.
  static Future<void> switchTo(String id) async {
    if (!_profiles.any((p) => p.id == id)) return;
    _activeId = id;
    await _save();
  }

  /// Deletes a non-default, non-active profile and its
  /// Hive box files. Returns false when refused.
  static Future<bool> delete(String id) async {
    if (id == defaultId || id == _activeId) return false;
    _profiles = _profiles.where((p) => p.id != id).toList();
    await _save();
    try {
      final dir = await getApplicationSupportDirectory();
      final hiveDir = Directory('${dir.path}/hive');
      if (await hiveDir.exists()) {
        await for (final entity in hiveDir.list()) {
          if (entity is File && entity.path.split('/').last.contains('_$id.')) {
            await entity.delete();
          }
        }
      }
    } catch (_) {}
    return true;
  }
}
