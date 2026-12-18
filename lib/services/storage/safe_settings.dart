import 'storage.dart';

/// Settings may be unavailable during bootstrap, tests or recovery.
T readSettingOrDefault<T>(SettingKey<T> key) {
  try {
    return GStorage.getSetting(key);
  } catch (_) {
    return key.defaultValue;
  }
}
