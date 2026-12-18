import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/pages/video/video_playback_args.dart';
import 'package:anikumo/services/local_media/local_video_library.dart';
import 'package:anikumo/services/torrent/torrent_engine.dart';
import 'package:anikumo/services/torrent/torrent_metadata.dart';

/// Batch 306 (#4): stream a torrent file through the
/// shared external playback session, fed by the task's
/// loopback relay (Range + wait-for-piece). The relay
/// is loopback-only, so the stream is marked private
/// like the NAS one.
OfflineVideoPlaybackArgs buildTorrentArgs({
  required TorrentTask task,
  required TorrentMetadata metadata,
  required TorrentFileEntry file,
  required Uri streamUrl,
}) {
  return OfflineVideoPlaybackArgs(
    bangumiItem: BangumiItem(
      id: localVideoBangumiIdFor('torrent/${metadata.infoHashHex}'),
      type: 2,
      name: metadata.name,
      nameCn: metadata.name,
      summary: '',
      airDate: '',
      airWeekday: 0,
      rank: 0,
      images: const {},
      tags: const [],
      alias: const [],
      ratingScore: 0,
      votes: 0,
      votesCount: const [],
      info: '',
    ),
    pluginName: 'torrent-stream',
    episodeNumber: 1,
    road: 0,
    downloadedEpisodes: [
      DownloadEpisode(
        1,
        file.name,
        0,
        DownloadStatus.completed,
        100,
        0,
        0,
        '',
        '',
        '',
        null,
        '',
        file.length,
        '',
      ),
    ],
    externalPlayback: true,
    localPathsByKey: {'0:1': streamUrl.toString()},
    privateStream: true,
    // The task keeps downloading after the player
    // closes; the torrent page owns its lifecycle.
    onSessionClosed: () async {},
  );
}
