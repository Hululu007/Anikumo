import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/pages/insights/traffic_stats_page.dart';
import 'package:anikumo/pages/insights/watch_calendar_page.dart';

/// Batch 304 (#9/#12): watch calendar + traffic usage.
final insightsModule = createModule(
  path: '/insights',
  register: (c) {
    c.route('/calendar', child: (context, state) => const WatchCalendarPage());
    c.route('/traffic', child: (context, state) => const TrafficStatsPage());
  },
);
