import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:anikumo/services/manga/manga_page_translation.dart';

/// Batch 299 (#16): paints translated blocks over a
/// manga page. The page image renders `BoxFit.contain`
/// inside [bounds] (the whole viewport in single-page
/// mode, one half in spread mode, the dialog box in
/// continuous mode); this overlay computes the same
/// contained rect and positions each block by its
/// page-normalized coordinates, so the translation
/// sits where the original text sits at any size.
///
/// Blocks are translucent-backed chips: the original
/// art stays partly visible around the text, and
/// [showOriginal] flips every chip to the recognized
/// source text for comparison.
class MangaTranslationOverlay extends StatelessWidget {
  const MangaTranslationOverlay({
    super.key,
    required this.translation,
    required this.showOriginal,
  });

  final MangaPageTranslation translation;
  final bool showOriginal;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounds = Size(constraints.maxWidth, constraints.maxHeight);
        final imageRect = containedRect(bounds, translation.aspect);
        return Stack(
          children: [
            for (final block in translation.blocks)
              _blockChip(block, imageRect),
          ],
        );
      },
    );
  }

  Widget _blockChip(MangaTranslatedBlock block, Rect imageRect) {
    final rect = Rect.fromLTWH(
      imageRect.left + block.rect.left * imageRect.width,
      imageRect.top + block.rect.top * imageRect.height,
      math.max(block.rect.width * imageRect.width, 24),
      math.max(block.rect.height * imageRect.height, 18),
    );
    final text = showOriginal ? block.original : block.translated;
    // Fit the font to the bubble: start from the block
    // height, shrink for long translations. FittedBox
    // does the final squeeze so text never spills.
    final fontSize = (rect.height * 0.42).clamp(9.0, 22.0);
    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(6),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: rect.width * 2.2),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.black87,
                  fontSize: fontSize,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The rect a `BoxFit.contain` image of [aspect]
/// (width/height) occupies inside [bounds], centered.
Rect containedRect(Size bounds, double aspect) {
  if (bounds.width <= 0 || bounds.height <= 0 || aspect <= 0) {
    return Rect.zero;
  }
  final boundsAspect = bounds.width / bounds.height;
  final Size size;
  if (aspect > boundsAspect) {
    size = Size(bounds.width, bounds.width / aspect);
  } else {
    size = Size(bounds.height * aspect, bounds.height);
  }
  return Rect.fromCenter(
    center: Offset(bounds.width / 2, bounds.height / 2),
    width: size.width,
    height: size.height,
  );
}
