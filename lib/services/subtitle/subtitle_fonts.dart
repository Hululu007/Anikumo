import 'dart:typed_data';

import 'package:anikumo/services/novel/novel_fonts.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 305 (#20): imported subtitle fonts.
///
/// Storage and validation are shared with the novel
/// reader's font import (B296): one catalog, one
/// directory, one SFNT check — a font imported for
/// reading can be picked for subtitles and vice versa.
/// Only the selection is separate
/// ([SettingsKeys.subtitleFontFamily]; '' = system).
abstract final class SubtitleFonts {
  /// Import size ceiling; CJK fonts run large, but a
  /// subtitle font past this is almost certainly a
  /// wrong pick.
  static const int maxBytes = 32 * 1024 * 1024;

  static List<NovelImportedFont> list() => NovelFonts.list();

  /// Selected family, resolved against the catalog so
  /// a deleted font falls back to system type.
  static String get selected => NovelFontCatalog.resolveSelection(
    list(),
    readSettingOrDefault(SettingsKeys.subtitleFontFamily),
  );

  /// Pure import gate, split out for tests. Returns an
  /// error key ('extension' / 'size' / 'invalid') or
  /// null when the file may be imported.
  static String? importError(String name, Uint8List bytes) {
    if (!NovelFontCatalog.accepts(name)) return 'extension';
    if (bytes.length > maxBytes) return 'size';
    if (!NovelFonts.validBytes(bytes)) return 'invalid';
    return null;
  }

  static Future<NovelImportedFont> importBytes(
    String name,
    Uint8List bytes,
  ) async {
    final error = importError(name, bytes);
    if (error != null) throw FormatException(error);
    return NovelFonts.importBytes(name, bytes);
  }

  static Future<void> select(String family) async {
    final resolved = NovelFontCatalog.resolveSelection(list(), family);
    if (resolved.isNotEmpty) {
      await NovelFonts.ensureLoaded(resolved);
    }
    await GStorage.putSetting(SettingsKeys.subtitleFontFamily, resolved);
  }

  /// Register the selected font with the engine;
  /// missing files / load errors revert to system type
  /// (catalog kept), mirroring the reader behavior.
  static Future<String?> loadSelected() async {
    final family = selected;
    if (family.isEmpty) return null;
    try {
      await NovelFonts.ensureLoaded(family);
      return family;
    } catch (_) {
      await GStorage.putSetting(SettingsKeys.subtitleFontFamily, '');
      return null;
    }
  }

  /// Delete from the shared catalog. The novel
  /// selection is cleared by [NovelFonts.remove] when
  /// it pointed here; the subtitle selection is
  /// cleared first for the same reason.
  static Future<void> remove(String id) async {
    final font = list().where((f) => f.id == id).firstOrNull;
    if (font != null && selected == font.family) {
      await GStorage.putSetting(SettingsKeys.subtitleFontFamily, '');
    }
    await NovelFonts.remove(id);
  }
}
