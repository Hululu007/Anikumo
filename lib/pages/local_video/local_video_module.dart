import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/pages/local_video/local_video_page.dart';

/// Batch 294 (#1): local video library route.
final localVideoModule = createModule(
  path: '/local-video',
  register: (c) {
    c.route('/', child: (context, state) => const LocalVideoPage());
  },
);
