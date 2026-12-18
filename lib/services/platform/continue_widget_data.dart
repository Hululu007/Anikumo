// Batch 298 (#9): shaping for the 继续观看 home-screen
// widget (ContinueWidgetProvider) — cover, progress and
// tap target on top of the B276 title/subtitle pair.
// Pure, so the shaping is unit-testable.

/// Deep link the widget tap fires. It lands in
/// AppDeepLinks, which re-reads the freshest continue
/// entry and opens that work through its own zone route
/// — exact for all four zones, unlike a title search.
const String kContinueWidgetDeepLink = 'anikumo://continue';

/// Progress as an integer percent for the widget's
/// ProgressBar, or -1 when the zone stores no total
/// (anime/novel) so the provider hides the bar instead
/// of showing a fabricated value.
int continueWidgetProgressPercent(double? progress) {
  if (progress == null || progress.isNaN || progress.isInfinite) return -1;
  return (progress.clamp(0.0, 1.0) * 100).round();
}

/// Change signature for the published widget state: the
/// publisher runs on startup and on every app resume,
/// and only rewrites the widget (and re-downloads the
/// cover) when something it shows actually changed.
String continueWidgetSignature({
  required String title,
  required String subtitle,
  required String coverUrl,
  required int progressPercent,
}) =>
    [title, subtitle, coverUrl, progressPercent].join('|');

/// Whether the cached cover file may be reused: same
/// source URL as last publish and the file still there.
bool continueWidgetCoverReusable({
  required String coverUrl,
  required String cachedCoverUrl,
  required bool cachedFileExists,
}) =>
    coverUrl.isNotEmpty && coverUrl == cachedCoverUrl && cachedFileExists;
