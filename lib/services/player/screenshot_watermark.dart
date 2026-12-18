import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 305 (#29): optional screenshot watermark.
///
/// Off by default — capture bytes pass through
/// untouched until the user opts in. When on, the mark
/// is burned into the PNG at capture time, so the
/// gallery save, the desktop candidate picker and any
/// later share/export all carry the same image.
class ScreenshotWatermarkSettings {
  final bool enabled;
  final bool showApp;
  final bool showWork;
  final bool showTime;

  /// 'topLeft' | 'topRight' | 'bottomLeft' |
  /// 'bottomRight'.
  final String corner;
  final double opacity;

  const ScreenshotWatermarkSettings({
    this.enabled = false,
    this.showApp = true,
    this.showWork = true,
    this.showTime = false,
    this.corner = 'bottomRight',
    this.opacity = 0.85,
  });

  static ScreenshotWatermarkSettings fromStorage() =>
      ScreenshotWatermarkSettings(
        enabled: readSettingOrDefault(SettingsKeys.screenshotWatermarkEnabled),
        showApp: readSettingOrDefault(SettingsKeys.screenshotWatermarkShowApp),
        showWork: readSettingOrDefault(
          SettingsKeys.screenshotWatermarkShowWork,
        ),
        showTime: readSettingOrDefault(
          SettingsKeys.screenshotWatermarkShowTime,
        ),
        corner: readSettingOrDefault(SettingsKeys.screenshotWatermarkCorner),
        opacity: readSettingOrDefault(SettingsKeys.screenshotWatermarkOpacity),
      );
}

/// Pure text assembly, split out for tests. Empty when
/// every part is off / blank — the caller then leaves
/// the image alone even if the switch is on.
String watermarkText(
  ScreenshotWatermarkSettings settings, {
  required String title,
  required String episode,
  required DateTime now,
}) {
  String pad(int value) => value.toString().padLeft(2, '0');
  final parts = <String>[
    if (settings.showApp) 'Anikumo',
    if (settings.showWork && title.trim().isNotEmpty)
      episode.trim().isEmpty
          ? title.trim()
          : '${title.trim()} · ${episode.trim()}',
    if (settings.showTime)
      '${now.year}-${pad(now.month)}-${pad(now.day)} '
          '${pad(now.hour)}:${pad(now.minute)}',
  ];
  return parts.join('  ');
}

abstract final class ScreenshotWatermark {
  /// Burn the mark into [png] when enabled; returns
  /// the original bytes untouched when disabled, when
  /// the text is empty, or when anything fails —
  /// a watermark must never lose a screenshot.
  static Future<Uint8List> apply(
    Uint8List png, {
    required String title,
    required String episode,
    DateTime? now,
  }) async {
    final settings = ScreenshotWatermarkSettings.fromStorage();
    if (!settings.enabled) return png;
    final text = watermarkText(
      settings,
      title: title,
      episode: episode,
      now: now ?? DateTime.now(),
    );
    if (text.isEmpty) return png;
    try {
      final codec = await ui.instantiateImageCodec(png);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final width = image.width.toDouble();
      final height = image.height.toDouble();
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImage(image, Offset.zero, Paint());

      final fontSize = (width * 0.022).clamp(14.0, 64.0);
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: Color.fromRGBO(255, 255, 255, settings.opacity),
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            shadows: const [Shadow(color: Color(0xAA000000), blurRadius: 4)],
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: width * 0.9);

      final padX = fontSize * 0.7;
      final padY = fontSize * 0.45;
      final margin = fontSize * 0.8;
      final boxWidth = painter.width + padX * 2;
      final boxHeight = painter.height + padY * 2;
      final left = settings.corner.endsWith('Left')
          ? margin
          : width - margin - boxWidth;
      final top = settings.corner.startsWith('top')
          ? margin
          : height - margin - boxHeight;
      final box = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, boxWidth, boxHeight),
        Radius.circular(fontSize * 0.5),
      );
      canvas.drawRRect(
        box,
        Paint()
          ..color = Color.fromRGBO(
            0,
            0,
            0,
            0.38 * settings.opacity.clamp(0.0, 1.0),
          ),
      );
      painter.paint(canvas, Offset(left + padX, top + padY));
      painter.dispose();

      final picture = recorder.endRecording();
      final rendered = await picture.toImage(image.width, image.height);
      final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      rendered.dispose();
      picture.dispose();
      codec.dispose();
      return data?.buffer.asUint8List() ?? png;
    } catch (_) {
      return png;
    }
  }
}
