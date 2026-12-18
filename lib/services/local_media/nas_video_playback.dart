import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/pages/video/video_playback_args.dart';
import 'package:anikumo/services/local_media/local_video_library.dart';
import 'package:anikumo/services/local_media/nas_video_library.dart';

/// Use the shared external playlist session without download/history lookup
/// or a rule resolver. The relay attaches credentials on the WebDAV leg only.
OfflineVideoPlaybackArgs buildNasVideoArgs({
  required NasVideoServer server,
  required List<NasVideoEntry> videos,
  required int startIndex,
  required Uri Function(int index) streamUrl,
  required Future<void> Function() close,
}) {
  final paths = {
    for (var i = 0; i < videos.length; i++)
      '0:${i + 1}': streamUrl(i).toString(),
  };
  return OfflineVideoPlaybackArgs(
    bangumiItem: BangumiItem(
      id: localVideoBangumiIdFor('${server.id}/${videos[startIndex].uri.path}'),
      type: 2,
      name: server.name,
      nameCn: server.name,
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
    pluginName: 'nas-webdav',
    episodeNumber: startIndex + 1,
    road: 0,
    downloadedEpisodes: [
      for (var i = 0; i < videos.length; i++)
        DownloadEpisode(
          i + 1,
          videos[i].name,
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
          videos[i].size,
          '',
        ),
    ],
    externalPlayback: true,
    localPathsByKey: paths,
    privateStream: true,
    onSessionClosed: close,
  );
}
