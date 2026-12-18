import 'dart:io';

import 'package:flutter/services.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:window_manager/window_manager.dart';
import 'package:anikumo/utils/device.dart';

/// Batch 116: the native "auto-enter PiP when leaving" flag has ONE
/// effective value, derived from both switches. In-app mini mode
/// always forces it off (the system PiP must not hijack leaving the
/// player); external mode honours the user's auto-enter switch.
/// Before this, the player page, the settings page and the PiP
/// sheet each pushed their own value, so the switches fought and
/// the behaviour depended on which screen was visited last.
bool effectiveAndroidAutoEnterPIP({
  required bool inAppMode,
  required bool autoEnter,
}) {
  return !inAppMode && autoEnter;
}

class PipUtils {
  static bool androidPIPInited = false;

  // 比例约分
  static Size getPIPAspectSize({required int width, required int height}) {
    if (width <= 0 || height <= 0) {
      return const Size(16, 9);
    }
    final int divisor = width.gcd(height);
    return Size(width / divisor, height / divisor);
  }

  static Future<bool> isAndroidPIPSupported() async {
    if (!Platform.isAndroid) {
      return false;
    }
    const pipChannel = MethodChannel('com.anikumo.app/pip');
    try {
      final bool? supported =
          await pipChannel.invokeMethod('isPictureInPictureSupported');
      return supported ?? false;
    } on PlatformException catch (e) {
      AnikumoLogger().e("Failed to check Android PIP support: '${e.message}'.");
      return false;
    }
  }

  static Future<bool> enterAndroidPIPWindow(
      {int width = 16, int height = 9}) async {
    if (!Platform.isAndroid) {
      return false;
    }
    final Size aspectSize = getPIPAspectSize(width: width, height: height);
    const pipChannel = MethodChannel('com.anikumo.app/pip');
    try {
      final bool? entered =
          await pipChannel.invokeMethod('enterPictureInPictureMode', {
        'width': aspectSize.width.toInt(),
        'height': aspectSize.height.toInt(),
      });
      return entered ?? false;
    } on PlatformException catch (e) {
      AnikumoLogger().e("Failed to enter Android PIP mode: '${e.message}'.");
      return false;
    }
  }

  static Future<void> updateAndroidPIPActions({
    required bool playing,
    required bool danmakuEnabled,
    int width = 16,
    int height = 9,
    Rect? sourceRect,
  }) async {
    if (!Platform.isAndroid) {
      return;
    }
    final Size aspectSize = getPIPAspectSize(width: width, height: height);
    const pipChannel = MethodChannel('com.anikumo.app/pip');
    try {
      await pipChannel.invokeMethod('updatePictureInPictureActions', {
        'playing': playing,
        'danmakuEnabled': danmakuEnabled,
        'width': aspectSize.width.toInt(),
        'height': aspectSize.height.toInt(),
        if (sourceRect != null) ...{
          'sourceLeft': sourceRect.left.round(),
          'sourceTop': sourceRect.top.round(),
          'sourceRight': sourceRect.right.round(),
          'sourceBottom': sourceRect.bottom.round(),
        },
      });
    } on PlatformException catch (e) {
      AnikumoLogger().e("Failed to update Android PIP actions: '${e.message}'.");
    }
  }

  /// Pushes the single effective auto-enter value (see
  /// [effectiveAndroidAutoEnterPIP]) to the native side. Every
  /// settings surface goes through here.
  static Future<void> syncAndroidAutoEnterPIP() async {
    await setAndroidAutoEnterPIPEnabled(
      effectiveAndroidAutoEnterPIP(
        inAppMode: GStorage.getSetting(SettingsKeys.pipInAppMode),
        autoEnter: GStorage.getSetting(SettingsKeys.androidAutoEnterPIP),
      ),
    );
  }

  static Future<void> setAndroidAutoEnterPIPEnabled(bool enabled) async {
    if (!Platform.isAndroid) {
      return;
    }
    const pipChannel = MethodChannel('com.anikumo.app/pip');
    try {
      await pipChannel.invokeMethod('setAndroidAutoEnterPIPEnabled', {
        'enabled': enabled,
      });
    } on PlatformException catch (e) {
      AnikumoLogger().e(
          "Failed to set Android auto-enter PIP enabled state: '${e.message}'.");
    }
  }

  static Future<void> setAndroidPIPInPlayerPage(bool inPlayerPage) async {
    if (!Platform.isAndroid) {
      return;
    }
    const pipChannel = MethodChannel('com.anikumo.app/pip');
    try {
      await pipChannel.invokeMethod('setAndroidPIPInPlayerPage', {
        'inPlayerPage': inPlayerPage,
      });
    } on PlatformException catch (e) {
      AnikumoLogger().e("Failed to set Android PIP page state: '${e.message}'.");
    }
  }

  /// Batch 297 (#27): desktop mini mode remembers the
  /// window bounds from before entry so exiting
  /// restores the exact previous size and position
  /// (it used to reset to a fixed 1280x860 centered).
  static Rect? _preMiniBounds;
  static bool _preMiniMaximized = false;

  static bool get desktopMiniActive => _preMiniBounds != null;

  /// Mini window size for a video aspect: 480 wide,
  /// clamped so very tall videos stay on screen.
  static Size desktopMiniSize({required int width, required int height}) {
    final Size aspectSize = getPIPAspectSize(width: width, height: height);
    final double aspectRatio = aspectSize.width / aspectSize.height;
    const double miniWidth = 480;
    final miniHeight = (miniWidth / aspectRatio).clamp(200.0, 640.0);
    return Size(miniWidth, miniHeight);
  }

  // 进入桌面迷你模式：置顶小窗，比例跟随播放源
  static Future<void> enterDesktopPIPWindow(
      {int width = 16, int height = 9}) async {
    if (_preMiniBounds == null) {
      _preMiniMaximized = await windowManager.isMaximized();
      if (_preMiniMaximized) await windowManager.unmaximize();
      _preMiniBounds = await windowManager.getBounds();
    }
    final Size aspectSize = getPIPAspectSize(width: width, height: height);
    await windowManager.setAlwaysOnTop(true);
    await windowManager.setAspectRatio(aspectSize.width / aspectSize.height);
    await windowManager.setSize(desktopMiniSize(width: width, height: height));
  }

  // 退出桌面迷你模式：恢复进入前的尺寸与位置
  static Future<void> exitDesktopPIPWindow() async {
    await windowManager.setAlwaysOnTop(false);
    await windowManager.setAspectRatio(0);
    final bounds = _preMiniBounds;
    final wasMaximized = _preMiniMaximized;
    _preMiniBounds = null;
    _preMiniMaximized = false;
    if (bounds != null) {
      await windowManager.setBounds(bounds);
      if (wasMaximized) await windowManager.maximize();
      return;
    }
    final lowResolution = await isLowResolution();
    await windowManager
        .setSize(lowResolution ? const Size(800, 600) : const Size(1280, 860));
    await windowManager.center();
  }

  static void initPipHandler({
    required Future<void> Function(String action) onAction,
    required void Function(bool inPipMode) onModeChanged,
  }) {
    const MethodChannel pipChannel = MethodChannel('com.anikumo.app/pip');
    if (androidPIPInited) return;
    androidPIPInited = true;

    pipChannel.setMethodCallHandler((call) async {
      if (!Platform.isAndroid) {
        return;
      }

      final Object? args = call.arguments;
      final Map? arguments = (args is Map) ? args : null;

      switch (call.method) {
        case 'onModeChanged':
          final bool? inPipMode = arguments?['isInPipMode'] as bool?;
          if (inPipMode != null) {
            onModeChanged(inPipMode);
          }
        case 'onAction':
          final String? action = arguments?['action'] as String?;
          if (action != null) {
            await onAction(action);
          }
      }
    });
  }

  static void disposePipHandler() {
    const MethodChannel pipChannel = MethodChannel('com.anikumo.app/pip');
    pipChannel.setMethodCallHandler(null);
    androidPIPInited = false;
  }
}
