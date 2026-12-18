import 'dart:convert';
import 'package:crypto/crypto.dart';

/// Provenance is app metadata, never injected into executable source rules.
class NovelSourceOrigin {
  const NovelSourceOrigin({
    this.url = '',
    required this.contentHash,
    required this.sourceHash,
  });
  final String url;

  /// Hash of the imported payload, including file/paste imports with no URL.
  final String contentHash;
  final String sourceHash;
  bool get canCheck {
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  Map<String, dynamic> toJson() => {
    'url': url,
    'contentHash': contentHash,
    'sourceHash': sourceHash,
  };

  static Map<String, NovelSourceOrigin> decode(String raw) {
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return {};
      return {
        for (final entry in json.entries)
          if (entry.value is Map)
            entry.key.toString(): NovelSourceOrigin(
              url: entry.value['url']?.toString() ?? '',
              contentHash: entry.value['contentHash']?.toString() ?? '',
              sourceHash: entry.value['sourceHash']?.toString() ?? '',
            ),
      };
    } catch (_) {
      return {};
    }
  }
}

abstract final class NovelSourceHash {
  static String text(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  static dynamic _canonical(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return {for (final key in keys) key: _canonical(value[key])};
    }
    if (value is List) return value.map(_canonical).toList();
    return value;
  }

  /// JSON formatting/key ordering is not a source-rule update.
  static String source(Map<String, dynamic> json) =>
      text(jsonEncode(_canonical(json)));
  static bool changed(String installedHash, String incomingHash) =>
      installedHash.isNotEmpty && installedHash != incomingHash;
}

class NovelSourceUpdate {
  const NovelSourceUpdate({
    required this.id,
    required this.origin,
    required this.contentHash,
    required this.incoming,
    required this.installedHash,
  });
  final String id;
  final NovelSourceOrigin origin;
  final String contentHash;
  final Map<String, dynamic> incoming;
  final String installedHash;
  bool get changed =>
      NovelSourceHash.changed(installedHash, NovelSourceHash.source(incoming));
}
