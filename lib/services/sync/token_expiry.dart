import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../i18n/app_strings.dart';
import '../notifications/notification_inbox.dart';
import '../storage/safe_settings.dart';
import '../storage/storage.dart';
import '../../utils/async_serial_queue.dart';

abstract final class TokenExpiry {
  static final revision = ValueNotifier<int>(0);
  static final _writes = AsyncSerialQueue();

  static String fingerprint(String token) =>
      sha256.convert(utf8.encode(token.trim())).toString();

  static bool shouldNotify({
    required int? status,
    required String token,
    required Set<String> reminded,
  }) =>
      (status == 401 || status == 403) &&
      token.trim().isNotEmpty &&
      !reminded.contains(fingerprint(token));

  static Map<String, Set<String>> _load() {
    try {
      final data = jsonDecode(
        readSettingOrDefault(SettingsKeys.expiredSyncTokensJson),
      );
      if (data is! Map) return {};
      return {
        for (final entry in data.entries)
          if (entry.value is List)
            entry.key.toString(): (entry.value as List)
                .whereType<String>()
                .toSet(),
      };
    } catch (_) {
      return {};
    }
  }

  static String _configured(String service) => readSettingOrDefault(
    service == 'Bangumi'
        ? SettingsKeys.bangumiAccessToken
        : SettingsKeys.anilistAccessToken,
  ).trim();

  static bool isExpired(String service) =>
      (_load()[service] ?? {}).contains(fingerprint(_configured(service)));

  static Future<void> _save(Map<String, Set<String>> state) async {
    await GStorage.putSetting(
      SettingsKeys.expiredSyncTokensJson,
      jsonEncode(state.map((k, v) => MapEntry(k, v.toList()))),
    );
    revision.value++;
  }

  static Future<void> report(
    String service,
    String token,
    int? status,
  ) => _writes.run(() async {
    // A rejected draft or stale request must not invalidate a new connection.
    if (token.trim() != _configured(service)) return;
    final state = _load();
    final reminded = state[service] ?? <String>{};
    if (!shouldNotify(status: status, token: token, reminded: reminded)) return;
    reminded.add(fingerprint(token));
    state[service] = reminded;
    try {
      await _save(state);
    } catch (_) {
      return;
    }
    await NotificationInbox.record(
      title: service,
      body: S.t('令牌已过期，请重新连接'),
      category: 'sync',
    );
  });

  /// Call only after successful explicit reconnection, not every successful API
  /// response (an old in-flight success must not clear a newly detected failure).
  static Future<void> reconnected(String service) => _writes.run(() async {
    final state = _load()..remove(service);
    try {
      await _save(state);
    } catch (_) {}
  });
}
