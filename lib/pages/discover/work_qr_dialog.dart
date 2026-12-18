import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:saver_gallery/saver_gallery.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/utils/device.dart';

/// Batch 276 (#60): the payload a work's QR code
/// carries — the app's own deep link, so any camera
/// or scanner app on the other phone opens Anikumo
/// straight at the work (bangumi link when an id is
/// known, title search otherwise).
String workDeepLink({required String title, int bangumiId = 0}) {
  if (bangumiId > 0) return 'anikumo://bangumi/$bangumiId';
  return 'anikumo://search?query=${Uri.encodeComponent(title)}';
}

/// Batch 297 (#24): what a share QR encodes. A real
/// http(s) work URL wins (any scanner can open it);
/// otherwise the anikumo:// deep link.
String workQrPayload({
  required String title,
  int bangumiId = 0,
  String? url,
}) {
  final trimmed = url?.trim() ?? '';
  final uri = Uri.tryParse(trimmed);
  if (uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty) {
    return trimmed;
  }
  return workDeepLink(title: title, bangumiId: bangumiId);
}

/// Renders [payload] as PNG bytes for saving/sharing.
Future<Uint8List?> renderWorkQrPng(String payload, {double size = 660}) async {
  final painter = QrPainter(
    data: payload,
    version: QrVersions.auto,
    gapless: true,
  );
  // White background composited manually (the painter's
  // own emptyColor is deprecated): a transparent QR is
  // unscannable on dark gallery backgrounds.
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, size, size),
    Paint()..color = Colors.white,
  );
  painter.paint(canvas, Size(size, size));
  final image = await recorder.endRecording().toImage(
        size.round(),
        size.round(),
      );
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

/// Shows a work's QR code for device-to-device
/// passing: the other phone scans it with its camera
/// and lands on the same work in Anikumo. Batch 297
/// (#24) adds saving the QR image and copying the
/// link, and detail pages across all four zones use
/// it as their share entry.
Future<void> showWorkQrCode(
  BuildContext context, {
  required String title,
  int bangumiId = 0,
  String? url,
}) {
  final link = workQrPayload(title: title, bangumiId: bangumiId, url: url);
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(S.t('二维码互传')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          QrImageView(
            data: link,
            version: QrVersions.auto,
            size: 220,
            backgroundColor: Colors.white,
          ),
          const SizedBox(height: 12),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(dialogContext).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Text(
            S.t('用另一台手机的相机扫一扫，在那台设备上打开这部作品'),
            textAlign: TextAlign.center,
            style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                  color: Theme.of(dialogContext).colorScheme.outline,
                ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: link));
            if (dialogContext.mounted) {
              AnikumoDialog.showToast(
                context: dialogContext,
                message: S.t('链接已复制'),
              );
            }
          },
          child: Text(S.t('复制链接')),
        ),
        TextButton(
          onPressed: () => _saveQrImage(dialogContext, title, link),
          child: Text(S.t('保存二维码')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(S.t('完成')),
        ),
      ],
    ),
  );
}

Future<void> _saveQrImage(
  BuildContext context,
  String title,
  String link,
) async {
  try {
    final bytes = await renderWorkQrPng(link);
    if (bytes == null) throw StateError('QR render failed');
    final safeTitle = title
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .trim();
    final fileName =
        '${safeTitle.isEmpty ? 'anikumo' : safeTitle}-qr.png';
    if (isDesktop()) {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('保存二维码'),
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['png'],
        bytes: bytes,
      );
      if (path != null && context.mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: S.t('二维码已保存'),
        );
      }
      return;
    }
    final result = await SaverGallery.saveImage(
      bytes,
      fileName: fileName,
      skipIfExists: false,
    );
    if (!result.isSuccess) {
      throw StateError(result.errorMessage ?? 'Gallery save failed');
    }
    if (context.mounted) {
      AnikumoDialog.showToast(context: context, message: S.t('已保存到相册'));
    }
  } catch (e) {
    AnikumoLogger().w('WorkQr: save failed', error: e);
    if (context.mounted) {
      AnikumoDialog.showToast(
        context: context,
        message: S.t('二维码保存失败，请重试'),
      );
    }
  }
}
