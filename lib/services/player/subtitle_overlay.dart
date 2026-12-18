import 'dart:io';

import 'package:flutter/services.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';

/// Batch 298 (#8): floating subtitle window — the current
/// subtitle line mirrored into an Android system overlay
/// (TYPE_APPLICATION_OVERLAY) so it stays readable over
/// other apps while playback continues in the background.
/// The native side is SubtitleOverlayService + the
/// `com.anikumo.app/subtitle_overlay` channel in
/// MainActivity; this file owns the Dart state machine and
/// the line cleanup. Android only: every entry point is a
/// no-op elsewhere and the toggle is hidden there.

/// Cleans raw mpv subtitle lines into the single string
/// the overlay shows: markup stripped, lines joined with
/// a newline, blank lines dropped. Pure — unit-tested.
String subtitleOverlayText(List<String> lines) {
  final cleaned = <String>[];
  for (final line in lines) {
    for (final part in line.split('\n')) {
      final plain = stripSubtitleMarkup(part).trim();
      if (plain.isNotEmpty) cleaned.add(plain);
    }
  }
  return cleaned.join('\n');
}

/// Whether the overlay may be shown right now. Pure —
/// unit-tested.
enum SubtitleOverlayPermission {
  /// Not Android: the feature does not exist here.
  unsupported,

  /// Android, but the draw-over-apps grant is missing.
  needsPermission,

  /// Android with the grant: the window may show.
  granted,
}

SubtitleOverlayPermission subtitleOverlayPermission({
  required bool isAndroid,
  required bool canDrawOverlays,
}) {
  if (!isAndroid) return SubtitleOverlayPermission.unsupported;
  return canDrawOverlays
      ? SubtitleOverlayPermission.granted
      : SubtitleOverlayPermission.needsPermission;
}

abstract final class SubtitleOverlay {
  static const MethodChannel _channel =
      MethodChannel('com.anikumo.app/subtitle_overlay');

  static bool get supported => Platform.isAndroid;

  static bool _showing = false;
  static String _lastText = '';

  /// Set by the player bridge so a double-tap close on
  /// the native window flips the Dart toggle back off.
  static void Function()? onClosedByUser;

  static bool get showing => _showing;

  static bool get enabledInSettings {
    try {
      return GStorage.getSetting(SettingsKeys.subtitleOverlayEnabled);
    } catch (_) {
      return false;
    }
  }

  static Future<void> setEnabledInSettings(bool value) async {
    try {
      await GStorage.putSetting(
        SettingsKeys.subtitleOverlayEnabled,
        value,
      );
    } catch (_) {}
  }

  static Future<SubtitleOverlayPermission> permission() async {
    if (!supported) return SubtitleOverlayPermission.unsupported;
    var canDraw = false;
    try {
      canDraw =
          await _channel.invokeMethod<bool>('canDrawOverlays') ?? false;
    } catch (e) {
      AnikumoLogger().w('SubtitleOverlay: permission check failed', error: e);
    }
    return subtitleOverlayPermission(
      isAndroid: true,
      canDrawOverlays: canDraw,
    );
  }

  /// Opens the system draw-over-apps settings page for
  /// this app. The user grants there and comes back; the
  /// toggle re-checks on the next tap.
  static Future<void> requestPermission() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('requestPermission');
    } catch (e) {
      AnikumoLogger().w('SubtitleOverlay: permission request failed', error: e);
    }
  }

  /// Shows the window (or updates its line). Returns
  /// false when the grant is missing so the caller can
  /// guide the user instead of failing silently.
  static Future<bool> show(String text) async {
    if (!supported) return false;
    _installClosedHandler();
    try {
      final ok = await _channel.invokeMethod<bool>('show', {'text': text});
      _showing = ok ?? false;
      if (_showing) _lastText = text;
      return _showing;
    } catch (e) {
      AnikumoLogger().w('SubtitleOverlay: show failed', error: e);
      _showing = false;
      return false;
    }
  }

  /// Forwards a new subtitle line; identical lines and a
  /// hidden window are dropped here so the channel is
  /// only touched on real changes.
  static Future<void> update(List<String> lines) async {
    if (!_showing) return;
    final text = subtitleOverlayText(lines);
    if (text == _lastText) return;
    _lastText = text;
    try {
      await _channel.invokeMethod<void>('update', {'text': text});
    } catch (e) {
      AnikumoLogger().w('SubtitleOverlay: update failed', error: e);
    }
  }

  static Future<void> hide() async {
    if (!supported) return;
    _showing = false;
    _lastText = '';
    try {
      await _channel.invokeMethod<void>('hide');
    } catch (e) {
      AnikumoLogger().w('SubtitleOverlay: hide failed', error: e);
    }
  }

  static bool _handlerInstalled = false;

  static void _installClosedHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onClosedByUser') {
        _showing = false;
        _lastText = '';
        onClosedByUser?.call();
      }
      return null;
    });
  }
}
