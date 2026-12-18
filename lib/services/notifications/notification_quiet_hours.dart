import '../storage/safe_settings.dart';
import '../storage/storage.dart';

abstract final class NotificationQuietHours {
  /// Local wall-clock minutes; inclusive start, exclusive end. Equal endpoints
  /// mean a full day, so 00:00–00:00 can intentionally silence all system pings.
  static bool contains({
    required bool enabled,
    required int start,
    required int end,
    required int minute,
  }) {
    if (!enabled ||
        start < 0 ||
        start >= 1440 ||
        end < 0 ||
        end >= 1440 ||
        minute < 0 ||
        minute >= 1440) {
      return false;
    }
    if (start == end) return true;
    return start < end
        ? minute >= start && minute < end
        : minute >= start || minute < end;
  }

  static bool get active {
    final now = DateTime.now();
    return contains(
      enabled: readSettingOrDefault(SettingsKeys.notificationQuietEnabled),
      start: readSettingOrDefault(SettingsKeys.notificationQuietStart),
      end: readSettingOrDefault(SettingsKeys.notificationQuietEnd),
      minute: now.hour * 60 + now.minute,
    );
  }
}
