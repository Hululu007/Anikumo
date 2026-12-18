import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../navigation.dart';
import '../deep_links/app_deep_links.dart';
import '../deep_links/anikumo_deep_link.dart';
import '../deep_links/shared_text.dart';
import '../i18n/app_strings.dart';
import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// Batch 300 (#17): clipboard work-link prompt. On launch
/// and on resume, if the clipboard holds a recognised
/// work link (anikumo:// or a Bangumi subject URL), offer
/// to open it. The same content prompts only once
/// (fingerprint persisted); the whole feature can be
/// turned off in settings (default on).
abstract final class ClipboardLinkWatch {
  static bool _checking = false;

  static Future<void> check() async {
    if (_checking) return;
    _checking = true;
    try {
      if (!readSettingOrDefault(SettingsKeys.clipboardLinkPromptEnabled)) {
        return;
      }
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      final action = parseClipboardText(text);
      if (action == null) return;
      final fingerprint = sharedTextFingerprint(text);
      final last = readSettingOrDefault(
        SettingsKeys.clipboardLinkLastFingerprint,
      );
      if (fingerprint == last) return;
      await GStorage.putSetting(
        SettingsKeys.clipboardLinkLastFingerprint,
        fingerprint,
      );
      final messenger = rootScaffoldMessengerKey.currentState;
      if (messenger == null || !messenger.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(S.t('剪贴板里有作品链接')),
          action: SnackBarAction(
            label: S.t('打开'),
            onPressed: () {
              switch (action) {
                case OpenSharedBangumi(:final id):
                  AppDeepLinks().openParsedLink(BangumiDeepLink(id));
                case OpenSharedSearch(:final query):
                  AppDeepLinks().openParsedLink(SearchDeepLink(query));
                case NoSharedAction():
                  break;
              }
            },
          ),
        ),
      );
    } catch (_) {
      // Clipboard access can be denied by the platform;
      // a failed check must never surface as an error.
    } finally {
      _checking = false;
    }
  }
}
