import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';

class NovelImportedFont {
  const NovelImportedFont({
    required this.id,
    required this.name,
    required this.extension,
  });

  final String id;
  final String name;
  final String extension;
  String get family => 'novel-import-$id';
  String get fileName => '$id.$extension';

  Map<String, String> toJson() => {
    'id': id,
    'name': name,
    'extension': extension,
  };
}

/// Pure catalog operations; paths are derived, never accepted from JSON.
abstract final class NovelFontCatalog {
  static bool accepts(String name) =>
      RegExp(r'\.(ttf|otf)$', caseSensitive: false).hasMatch(name);

  static List<NovelImportedFont> decode(String raw) {
    final result = <NovelImportedFont>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final entry in decoded) {
          if (entry is! Map ||
              entry['id'] is! String ||
              entry['name'] is! String ||
              entry['extension'] is! String) {
            continue;
          }
          final id = entry['id'] as String;
          final ext = (entry['extension'] as String).toLowerCase();
          if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id) ||
              !{'ttf', 'otf'}.contains(ext) ||
              (entry['name'] as String).trim().isEmpty ||
              result.any((f) => f.id == id)) {
            continue;
          }
          result.add(
            NovelImportedFont(id: id, name: entry['name'], extension: ext),
          );
        }
      }
    } catch (_) {
      /* A bad catalog must not break the reader. */
    }
    return result;
  }

  static String encode(List<NovelImportedFont> fonts) =>
      jsonEncode([for (final font in fonts) font.toJson()]);

  static List<NovelImportedFont> upsert(
    List<NovelImportedFont> fonts,
    NovelImportedFont font,
  ) => [...fonts.where((f) => f.id != font.id), font];

  static ({List<NovelImportedFont> fonts, String selected}) remove(
    List<NovelImportedFont> fonts,
    String selected,
    String id,
  ) {
    final kept = fonts.where((f) => f.id != id).toList();
    return (fonts: kept, selected: resolveSelection(kept, selected));
  }

  static String resolveSelection(
    List<NovelImportedFont> fonts,
    String family,
  ) => fonts.any((f) => f.family == family) ? family : '';
}

/// App-owned copies only. Runtime fonts are loaded once per process, but
/// selection/catalog are read from disk preferences on every reader entry.
abstract final class NovelFonts {
  static final Map<String, Future<void>> _loads = {};

  static List<NovelImportedFont> list() => NovelFontCatalog.decode(
    readSettingOrDefault(SettingsKeys.novelImportedFontsJson),
  );

  static String get selected => NovelFontCatalog.resolveSelection(
    list(),
    readSettingOrDefault(SettingsKeys.novelFontFamily),
  );

  static Future<Directory> _directory() async {
    final documents = await getApplicationDocumentsDirectory();
    return Directory('${documents.path}/novel_fonts').create(recursive: true);
  }

  static Future<void> _load(NovelImportedFont font, Uint8List bytes) async {
    final existing = _loads[font.family];
    if (existing != null) return existing;
    final loader = FontLoader(font.family)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    final future = loader.load();
    _loads[font.family] = future;
    try {
      await future;
    } catch (_) {
      _loads.remove(font.family);
      rethrow;
    }
  }

  /// Basic SFNT validation before FontLoader; rejects renamed non-font files.
  static bool validBytes(Uint8List bytes) {
    if (bytes.length < 12) return false;
    final signature = ByteData.sublistView(bytes).getUint32(0);
    if (!{0x00010000, 0x4F54544F, 0x74727565}.contains(signature)) return false;
    final tables = ByteData.sublistView(bytes).getUint16(4);
    if (tables == 0 || bytes.length < 12 + tables * 16) return false;
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < tables; i++) {
      final offset = data.getUint32(12 + i * 16 + 8);
      final length = data.getUint32(12 + i * 16 + 12);
      if (offset > bytes.length || length > bytes.length - offset) return false;
    }
    return true;
  }

  static Future<NovelImportedFont> importBytes(
    String name,
    Uint8List bytes,
  ) async {
    if (!NovelFontCatalog.accepts(name) || !validBytes(bytes)) {
      throw const FormatException('Invalid font file');
    }
    final font = NovelImportedFont(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.split(RegExp(r'[/\\]')).last,
      extension: name.split('.').last.toLowerCase(),
    );
    final directory = await _directory();
    final file = File('${directory.path}/${font.fileName}');
    try {
      await file.writeAsBytes(bytes, flush: true);
      await _load(font, bytes);
      await GStorage.putSetting(
        SettingsKeys.novelImportedFontsJson,
        NovelFontCatalog.encode(NovelFontCatalog.upsert(list(), font)),
      );
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
    return font;
  }

  /// Batch 305 (#20): register one catalog font with
  /// the engine without touching the novel selection —
  /// the subtitle font picker shares this catalog and
  /// storage but keeps its own selection key.
  static Future<void> ensureLoaded(String family) async {
    final font = list().where((f) => f.family == family).firstOrNull;
    if (font == null) return;
    final directory = await _directory();
    await _load(
      font,
      await File('${directory.path}/${font.fileName}').readAsBytes(),
    );
  }

  static Future<void> select(String family) async {
    final resolved = NovelFontCatalog.resolveSelection(list(), family);
    if (resolved.isNotEmpty) {
      final font = list().firstWhere((f) => f.family == resolved);
      final directory = await _directory();
      await _load(
        font,
        await File('${directory.path}/${font.fileName}').readAsBytes(),
      );
    }
    await GStorage.putSetting(SettingsKeys.novelFontFamily, resolved);
  }

  /// Called before reader rendering on each entry/restart. Missing files and
  /// load errors safely revert to system typography, retaining the catalog.
  static Future<String?> loadSelected() async {
    final family = selected;
    if (family.isEmpty) return null;
    try {
      await select(family);
      return family;
    } catch (_) {
      await GStorage.putSetting(SettingsKeys.novelFontFamily, '');
      return null;
    }
  }

  static Future<void> remove(String id) async {
    final fonts = list();
    final font = fonts.where((f) => f.id == id).firstOrNull;
    if (font == null) return;
    final directory = await _directory();
    final file = File('${directory.path}/${font.fileName}');
    if (await file.exists()) await file.delete();
    final result = NovelFontCatalog.remove(fonts, selected, id);
    // Clear the selection first: it must never reference a deleted file.
    await GStorage.putSetting(SettingsKeys.novelFontFamily, result.selected);
    await GStorage.putSetting(
      SettingsKeys.novelImportedFontsJson,
      NovelFontCatalog.encode(result.fonts),
    );
  }
}
