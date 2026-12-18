import 'package:media_kit/media_kit.dart';

/// Batch 299 (#22): clarity (quality) selection.
///
/// Two real sources of multiple renditions, never
/// invented ones:
///   * the player's own video tracks — an HLS/DASH
///     master playlist surfaces every variant as a
///     [VideoTrack] in mpv, and switching tracks keeps
///     the playhead where it is;
///   * the master playlist itself, parsed here, for
///     streams where mpv only exposed the picked
///     variant — switching reopens the variant URL at
///     the saved position.
/// A single-rendition line reports exactly that; the
/// sheet shows 「当前线路仅一种清晰度」 instead of
/// fake tiers.

/// One selectable rendition, from either source.
class QualityOption {
  const QualityOption({
    required this.label,
    this.track,
    this.uri,
    this.width,
    this.height,
    this.bitrate,
  });

  /// Display label, e.g. `1080p · 4.2 Mbps`.
  final String label;

  /// The player track to select, when the rendition
  /// came from the player's track list.
  final VideoTrack? track;

  /// The variant URL to reopen, when the rendition
  /// came from parsing the master playlist.
  final String? uri;

  final int? width;
  final int? height;

  /// Bits per second, when known.
  final int? bitrate;

  /// Identity for "is this the current one" checks.
  String get id => track?.id ?? uri ?? label;
}

/// `1080p` from a height; falls back to `WxH`, then to
/// the bitrate alone, then to a neutral marker the
/// caller replaces with a localized string.
String qualityLabel({int? width, int? height, int? bitrate}) {
  final parts = <String>[];
  if (height != null && height > 0) {
    parts.add('${height}p');
  } else if (width != null && width > 0) {
    parts.add('${width}w');
  }
  if (bitrate != null && bitrate > 0) {
    parts.add('${(bitrate / 1000000).toStringAsFixed(1)} Mbps');
  }
  return parts.join(' · ');
}

/// Renditions from the player's video tracks: real
/// tracks only (no auto/no placeholders, no cover-art
/// image tracks), deduplicated by resolution+bitrate,
/// best first.
List<QualityOption> qualityOptionsFromTracks(List<VideoTrack> tracks) {
  final seen = <String>{};
  final options = <QualityOption>[];
  for (final track in tracks) {
    if (track.id == 'auto' || track.id == 'no') continue;
    if (track.image == true || track.albumart == true) continue;
    final key = '${track.w}x${track.h}@${track.bitrate}';
    if (!seen.add(key)) continue;
    options.add(
      QualityOption(
        label: qualityLabel(
          width: track.w,
          height: track.h,
          bitrate: track.bitrate,
        ),
        track: track,
        width: track.w,
        height: track.h,
        bitrate: track.bitrate,
      ),
    );
  }
  options.sort(_bestFirst);
  return options;
}

int _bestFirst(QualityOption a, QualityOption b) {
  final byHeight = (b.height ?? 0).compareTo(a.height ?? 0);
  if (byHeight != 0) return byHeight;
  final byBitrate = (b.bitrate ?? 0).compareTo(a.bitrate ?? 0);
  if (byBitrate != 0) return byBitrate;
  return (b.width ?? 0).compareTo(a.width ?? 0);
}

/// Whether [url] looks like an HLS playlist worth
/// fetching for variant parsing.
bool looksLikeHlsPlaylist(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  if (uri.scheme != 'http' && uri.scheme != 'https') return false;
  return uri.path.toLowerCase().endsWith('.m3u8');
}

/// Parses an HLS master playlist's `#EXT-X-STREAM-INF`
/// variants. [baseUrl] resolves relative variant URIs.
/// A media playlist (no variants) parses to empty —
/// that is the single-rendition answer, not an error.
/// Malformed lines are skipped, never thrown on.
List<QualityOption> parseHlsMasterPlaylist(String content, String baseUrl) {
  final base = Uri.tryParse(baseUrl);
  final lines = content.split(RegExp(r'\r?\n'));
  final options = <QualityOption>[];
  final seen = <String>{};
  Map<String, String>? pending;
  for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXT-X-STREAM-INF:')) {
      pending = _parseAttributeList(
        line.substring('#EXT-X-STREAM-INF:'.length),
      );
      continue;
    }
    if (line.startsWith('#')) continue;
    // A URI line: only a variant when a STREAM-INF
    // preceded it; segment URIs of a media playlist
    // have no pending attributes and are ignored.
    final attrs = pending;
    pending = null;
    if (attrs == null) continue;
    final resolved = base == null ? line : base.resolve(line).toString();
    if (!seen.add(resolved)) continue;
    int? width;
    int? height;
    final resolution = attrs['RESOLUTION'];
    if (resolution != null) {
      final match = RegExp(r'^(\d+)x(\d+)$').firstMatch(resolution.trim());
      if (match != null) {
        width = int.tryParse(match.group(1)!);
        height = int.tryParse(match.group(2)!);
      }
    }
    final bitrate =
        int.tryParse(attrs['AVERAGE-BANDWIDTH'] ?? '') ??
        int.tryParse(attrs['BANDWIDTH'] ?? '');
    final name = attrs['NAME']?.trim();
    final label = qualityLabel(width: width, height: height, bitrate: bitrate);
    options.add(
      QualityOption(
        label: label.isNotEmpty
            ? label
            : (name != null && name.isNotEmpty ? name : resolved),
        uri: resolved,
        width: width,
        height: height,
        bitrate: bitrate,
      ),
    );
  }
  options.sort(_bestFirst);
  return options;
}

/// Splits an HLS attribute list (`BANDWIDTH=800000,
/// RESOLUTION=1280x720,CODECS="avc1.640028,mp4a.40.2"`)
/// respecting quoted commas.
Map<String, String> _parseAttributeList(String text) {
  final attrs = <String, String>{};
  var i = 0;
  while (i < text.length) {
    final eq = text.indexOf('=', i);
    if (eq < 0) break;
    final key = text.substring(i, eq).trim().toUpperCase();
    var value = '';
    var j = eq + 1;
    if (j < text.length && text[j] == '"') {
      final end = text.indexOf('"', j + 1);
      if (end < 0) {
        value = text.substring(j + 1);
        j = text.length;
      } else {
        value = text.substring(j + 1, end);
        j = end + 1;
      }
    } else {
      final comma = text.indexOf(',', j);
      if (comma < 0) {
        value = text.substring(j);
        j = text.length;
      } else {
        value = text.substring(j, comma);
        j = comma;
      }
    }
    if (key.isNotEmpty) attrs[key] = value.trim();
    // Skip the separating comma (and any spaces).
    while (j < text.length && (text[j] == ',' || text[j] == ' ')) {
      j++;
    }
    i = j;
  }
  return attrs;
}

/// The option matching the currently playing track /
/// URL, or null when none can be identified (the sheet
/// then shows no checkmark rather than guessing).
QualityOption? currentQualityOption(
  List<QualityOption> options, {
  String? currentTrackId,
  String? currentUrl,
}) {
  for (final option in options) {
    if (currentTrackId != null &&
        option.track != null &&
        option.track!.id == currentTrackId) {
      return option;
    }
    if (currentUrl != null && option.uri == currentUrl) {
      return option;
    }
  }
  return null;
}
