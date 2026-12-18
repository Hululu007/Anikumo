import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/pages/local_video/local_video_page.dart';
import 'package:anikumo/pages/local_video/local_poster_wall.dart';
import 'package:anikumo/pages/local_video/nas_video_page.dart';
import 'package:anikumo/pages/local_video/torrent_page.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/local_media/local_video_library.dart';
import 'package:anikumo/services/local_media/local_video_posters.dart';
import 'package:anikumo/services/local_media/nas_video_library.dart';

/// Batch 294 (#1): local video library route.
final localVideoModule = createModule(
  path: '/local-video',
  register: (c) {
    c.route('/', child: (context, state) => const LocalVideoPage());
    c.route(
      '/posters',
      child: (context, state) => switch (state.arguments) {
        (
          LocalPosterGroup group,
          LocalPosterScraper scraper,
          LocalVideoLibraryStore store,
        ) =>
          LocalPosterEpisodesPage(group: group, scraper: scraper, store: store),
        _ => Scaffold(body: Center(child: Text(S.t('暂无匹配海报')))),
      },
    );
    c.route('/nas', child: (context, state) => const NasVideoPage());
    // Batch 306 (#4): magnet / BT stream-while-downloading.
    c.route('/torrent', child: (context, state) => const TorrentPage());
    c.route(
      '/nas/browse',
      child: (context, state) => switch (state.arguments) {
        (NasVideoServer server, NasVideoServerStore store) =>
          NasVideoBrowsePage(server: server, store: store),
        _ => const NasVideoPage(),
      },
    );
  },
);
