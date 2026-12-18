import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Batch 306 (#4): magnet / .torrent parsing.
///
/// No BitTorrent dependency exists in the app and the
/// sandbox cannot fetch one to verify it compiles, so
/// the engine in torrent_engine.dart is a small pure-
/// Dart implementation (tracker announce + peer wire +
/// BEP 9 metadata). This file is the pure parsing half:
/// bencode with raw-span tracking (the info hash is the
/// SHA-1 of the info dict's exact bytes), magnet URIs,
/// and the file table. All of it is unit-tested without
/// sockets.

/// One file inside a torrent, with its byte offset in
/// the torrent's logical stream.
class TorrentFileEntry {
  const TorrentFileEntry({
    required this.path,
    required this.length,
    required this.offset,
  });

  final String path;
  final int length;
  final int offset;

  int get end => offset + length;

  String get name => path.split('/').last;

  bool get isVideo {
    final lower = name.toLowerCase();
    return const [
      '.mp4',
      '.mkv',
      '.avi',
      '.mov',
      '.webm',
      '.m4v',
      '.ts',
      '.flv',
      '.wmv',
      '.mpg',
      '.mpeg',
    ].any(lower.endsWith);
  }
}

/// Parsed torrent metadata (v1 / hybrid v1 side).
class TorrentMetadata {
  const TorrentMetadata({
    required this.name,
    required this.infoHash,
    required this.pieceLength,
    required this.pieceHashes,
    required this.files,
    required this.trackers,
    required this.infoDictBytes,
  });

  final String name;

  /// 20-byte SHA-1 info hash.
  final Uint8List infoHash;
  final int pieceLength;

  /// One 20-byte SHA-1 per piece.
  final List<Uint8List> pieceHashes;
  final List<TorrentFileEntry> files;
  final List<String> trackers;

  /// Exact bencoded info dict (for BEP 9 serving and
  /// resume files).
  final Uint8List infoDictBytes;

  int get totalLength => files.isEmpty ? 0 : files.last.end;

  int get pieceCount => pieceHashes.length;

  String get infoHashHex =>
      infoHash.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Length of piece [index] (the last piece is short).
  int pieceSize(int index) {
    final start = index * pieceLength;
    final remaining = totalLength - start;
    return remaining < pieceLength ? remaining : pieceLength;
  }

  /// First/last piece index covering [file].
  ({int first, int last}) piecesForFile(TorrentFileEntry file) {
    if (file.length == 0) return (first: 0, last: -1);
    return (
      first: file.offset ~/ pieceLength,
      last: (file.end - 1) ~/ pieceLength,
    );
  }

  List<TorrentFileEntry> get videoFiles =>
      files.where((f) => f.isVideo).toList();

  /// The file a player would open first: the largest
  /// video file, or null when the torrent has none.
  TorrentFileEntry? get mainVideoFile {
    final videos = videoFiles;
    if (videos.isEmpty) return null;
    return videos.reduce((a, b) => a.length >= b.length ? a : b);
  }
}

/// A parsed magnet URI.
class MagnetLink {
  const MagnetLink({
    required this.infoHash,
    this.displayName,
    this.trackers = const [],
  });

  final Uint8List infoHash;
  final String? displayName;
  final List<String> trackers;

  String get infoHashHex =>
      infoHash.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Parses `magnet:?xt=urn:btih:...&dn=...&tr=...`.
  /// Accepts 40-char hex and 32-char base32 info hashes.
  /// Returns null for anything else (including v2-only
  /// `urn:btmh:` links, which this engine cannot fetch
  /// metadata for — the UI says so instead of faking).
  static MagnetLink? parse(String text) {
    final trimmed = text.trim();
    if (!trimmed.toLowerCase().startsWith('magnet:?')) return null;
    final params = <String, List<String>>{};
    for (final pair in trimmed.substring(8).split('&')) {
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final key = Uri.decodeComponent(pair.substring(0, eq));
      final value = Uri.decodeComponent(
        pair.substring(eq + 1).replaceAll('+', ' '),
      );
      params.putIfAbsent(key, () => []).add(value);
    }
    Uint8List? hash;
    for (final xt in params['xt'] ?? const <String>[]) {
      final lower = xt.toLowerCase();
      if (lower.startsWith('urn:btih:')) {
        hash = decodeInfoHash(xt.substring(9).trim());
        if (hash != null) break;
      }
    }
    if (hash == null) return null;
    return MagnetLink(
      infoHash: hash,
      displayName: params['dn']?.firstOrNull,
      trackers: params['tr'] ?? const [],
    );
  }

  /// 40-char hex or 32-char base32 → 20 bytes.
  static Uint8List? decodeInfoHash(String text) {
    final clean = text.trim();
    if (clean.length == 40 && RegExp(r'^[0-9a-fA-F]+$').hasMatch(clean)) {
      return Uint8List.fromList([
        for (var i = 0; i < 40; i += 2)
          int.parse(clean.substring(i, i + 2), radix: 16),
      ]);
    }
    if (clean.length == 32) {
      const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
      final upper = clean.toUpperCase();
      var bits = 0;
      var value = 0;
      final out = <int>[];
      for (final ch in upper.split('')) {
        final index = alphabet.indexOf(ch);
        if (index < 0) return null;
        value = (value << 5) | index;
        bits += 5;
        if (bits >= 8) {
          bits -= 8;
          out.add((value >> bits) & 0xff);
        }
      }
      if (out.length == 20) return Uint8List.fromList(out);
    }
    return null;
  }
}

/// Bencode decoder that also reports the raw byte span
/// of the top-level `info` value, so the info hash can
/// be computed over the exact original bytes.
class Bencode {
  Bencode._();

  /// Decodes [bytes]; returns the value plus, when the
  /// top level is a dict containing `info`, the raw
  /// bytes of that value. Throws [FormatException] on
  /// malformed input.
  static ({Object? value, Uint8List? infoBytes}) decode(Uint8List bytes) {
    final parser = _BencodeParser(bytes);
    final value = parser.parseValue(topLevel: true);
    if (parser.pos != bytes.length) {
      throw const FormatException('trailing bytes');
    }
    return (value: value, infoBytes: parser.infoBytes);
  }

  /// Encodes maps (string keys, sorted), lists, ints,
  /// strings and byte strings.
  static Uint8List encode(Object? value) {
    final out = BytesBuilder();
    _encodeInto(out, value);
    return out.toBytes();
  }

  static void _encodeInto(BytesBuilder out, Object? value) {
    switch (value) {
      case int v:
        out.add(utf8.encode('i${v}e'));
      case String v:
        final bytes = utf8.encode(v);
        out.add(utf8.encode('${bytes.length}:'));
        out.add(bytes);
      case Uint8List v:
        out.add(utf8.encode('${v.length}:'));
        out.add(v);
      case List v:
        out.addByte(0x6c); // l
        for (final item in v) {
          _encodeInto(out, item);
        }
        out.addByte(0x65); // e
      case Map v:
        out.addByte(0x64); // d
        final keys = v.keys.map((k) => '$k').toList()..sort();
        for (final key in keys) {
          _encodeInto(out, key);
          _encodeInto(out, v[key]);
        }
        out.addByte(0x65);
      default:
        throw ArgumentError('cannot bencode $value');
    }
  }
}

class _BencodeParser {
  _BencodeParser(this.bytes);

  final Uint8List bytes;
  int pos = 0;
  Uint8List? infoBytes;

  Object? parseValue({bool topLevel = false}) {
    if (pos >= bytes.length) {
      throw const FormatException('unexpected end');
    }
    final marker = bytes[pos];
    if (marker == 0x69) {
      // i<digits>e
      final end = bytes.indexOf(0x65, pos);
      if (end < 0) throw const FormatException('unterminated int');
      final text = ascii.decode(bytes.sublist(pos + 1, end));
      pos = end + 1;
      final value = int.tryParse(text);
      if (value == null) throw const FormatException('bad int');
      return value;
    }
    if (marker == 0x6c) {
      pos++;
      final list = <Object?>[];
      while (pos < bytes.length && bytes[pos] != 0x65) {
        list.add(parseValue());
      }
      if (pos >= bytes.length) {
        throw const FormatException('unterminated list');
      }
      pos++;
      return list;
    }
    if (marker == 0x64) {
      pos++;
      final map = <String, Object?>{};
      while (pos < bytes.length && bytes[pos] != 0x65) {
        final key = parseValue();
        if (key is! Uint8List) {
          throw const FormatException('dict key is not a string');
        }
        final keyText = utf8.decode(key, allowMalformed: true);
        final valueStart = pos;
        final value = parseValue();
        if (topLevel && keyText == 'info') {
          infoBytes = Uint8List.sublistView(bytes, valueStart, pos);
        }
        map[keyText] = value;
      }
      if (pos >= bytes.length) {
        throw const FormatException('unterminated dict');
      }
      pos++;
      return map;
    }
    if (marker >= 0x30 && marker <= 0x39) {
      final colon = bytes.indexOf(0x3a, pos);
      if (colon < 0) throw const FormatException('missing colon');
      final length = int.tryParse(ascii.decode(bytes.sublist(pos, colon)));
      if (length == null || length < 0) {
        throw const FormatException('bad string length');
      }
      final start = colon + 1;
      if (start + length > bytes.length) {
        throw const FormatException('string overruns input');
      }
      pos = start + length;
      return Uint8List.sublistView(bytes, start, pos);
    }
    throw FormatException('bad marker $marker at $pos');
  }
}

String _asText(Object? value) => switch (value) {
  Uint8List bytes => utf8.decode(bytes, allowMalformed: true),
  String text => text,
  _ => '',
};

/// Builds [TorrentMetadata] from a .torrent file's
/// bytes. Throws [FormatException] with a readable
/// reason when the file is not a usable v1 torrent.
TorrentMetadata parseTorrentFile(Uint8List bytes) {
  final decoded = Bencode.decode(bytes);
  final root = decoded.value;
  if (root is! Map<String, Object?>) {
    throw const FormatException('not a torrent file');
  }
  final info = root['info'];
  final infoBytes = decoded.infoBytes;
  if (info is! Map<String, Object?> || infoBytes == null) {
    throw const FormatException('missing info dict');
  }
  final trackers = <String>[];
  final announce = _asText(root['announce']);
  if (announce.isNotEmpty) trackers.add(announce);
  final announceList = root['announce-list'];
  if (announceList is List) {
    for (final tier in announceList) {
      if (tier is List) {
        for (final url in tier) {
          final text = _asText(url);
          if (text.isNotEmpty && !trackers.contains(text)) {
            trackers.add(text);
          }
        }
      }
    }
  }
  return metadataFromInfoDict(info, infoBytes: infoBytes, trackers: trackers);
}

/// Builds metadata from a decoded info dict (also used
/// after BEP 9 metadata download, where [infoBytes] is
/// the downloaded dict and its SHA-1 must match the
/// magnet's hash — the caller checks).
TorrentMetadata metadataFromInfoDict(
  Map<String, Object?> info, {
  required Uint8List infoBytes,
  List<String> trackers = const [],
}) {
  final name = _asText(info['name.utf-8']).isNotEmpty
      ? _asText(info['name.utf-8'])
      : _asText(info['name']);
  final pieceLength = info['piece length'];
  final pieces = info['pieces'];
  if (name.isEmpty || pieceLength is! int || pieceLength <= 0) {
    throw const FormatException('bad info dict');
  }
  if (pieces is! Uint8List || pieces.length % 20 != 0) {
    throw const FormatException('bad pieces field');
  }
  final files = <TorrentFileEntry>[];
  var offset = 0;
  final fileList = info['files'];
  if (fileList is List) {
    for (final entry in fileList) {
      if (entry is! Map<String, Object?>) continue;
      final length = entry['length'];
      if (length is! int || length < 0) continue;
      final pathParts = entry['path.utf-8'] ?? entry['path'];
      final parts = <String>[
        if (pathParts is List)
          for (final part in pathParts) _asText(part),
      ].where((p) => p.isNotEmpty && p != '..' && p != '.').toList();
      if (parts.isEmpty) continue;
      files.add(
        TorrentFileEntry(path: parts.join('/'), length: length, offset: offset),
      );
      offset += length;
    }
  } else {
    final length = info['length'];
    if (length is! int || length < 0) {
      throw const FormatException('missing length');
    }
    files.add(TorrentFileEntry(path: name, length: length, offset: 0));
    offset = length;
  }
  if (files.isEmpty || offset == 0) {
    throw const FormatException('no files in torrent');
  }
  final expectedPieces = (offset + pieceLength - 1) ~/ pieceLength;
  if (pieces.length ~/ 20 != expectedPieces) {
    throw const FormatException('piece count mismatch');
  }
  return TorrentMetadata(
    name: name,
    infoHash: Uint8List.fromList(sha1.convert(infoBytes).bytes),
    pieceLength: pieceLength,
    pieceHashes: [
      for (var i = 0; i < expectedPieces; i++)
        Uint8List.sublistView(pieces, i * 20, i * 20 + 20),
    ],
    files: files,
    trackers: trackers,
    infoDictBytes: infoBytes,
  );
}

/// Fallback public trackers for magnets that carry no
/// `tr=` of their own. Only used to find peers; the
/// torrent's own trackers always come first.
const List<String> kFallbackTrackers = [
  'udp://tracker.opentrackr.org:1337/announce',
  'udp://open.stealth.si:80/announce',
  'udp://tracker.torrent.eu.org:451/announce',
  'https://tracker.tamersunion.org:443/announce',
];
