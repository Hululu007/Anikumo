import 'dart:io';

import 'package:flutter/services.dart';

import '../deep_links/app_deep_links.dart';
import '../deep_links/anikumo_deep_link.dart';
import '../deep_links/shared_text.dart';
import '../logging/logger.dart';

/// Batch 300 (#16): Android share-sheet receiver. Other
/// apps share text/links into Anikumo (ACTION_SEND
/// text/plain, declared on MainActivity); the native side
/// forwards the text over this channel — once for the
/// cold-start intent, then live via onSharedText.
/// iOS/desktop have no such entry and this stays inert.
abstract final class ShareIntent {
  static const _channel = MethodChannel('com.anikumo.app/share_intent');
  static bool _started = false;

  static void start() {
    if (_started || !Platform.isAndroid) return;
    _started = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText' && call.arguments is String) {
        _handle(call.arguments as String);
      }
      return null;
    });
    _channel
        .invokeMethod<String>('getInitialSharedText')
        .then((text) {
          if (text != null && text.trim().isNotEmpty) _handle(text);
        })
        .catchError((Object error) {
          AnikumoLogger().w('Share intent: initial text failed', error: error);
        });
  }

  static void _handle(String text) {
    switch (parseSharedText(text)) {
      case OpenSharedBangumi(:final id):
        AppDeepLinks().openParsedLink(BangumiDeepLink(id));
      case OpenSharedSearch(:final query):
        AppDeepLinks().openParsedLink(SearchDeepLink(query));
      case NoSharedAction():
        break;
    }
  }
}
