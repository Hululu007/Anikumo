import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/pages/social/friends_page.dart';
import 'package:anikumo/pages/social/person_follows_page.dart';

/// Batch 303 (#7/#8): friends activity + followed
/// persons routes.
final socialModule = createModule(
  path: '/social',
  register: (c) {
    c.route('/friends', child: (context, state) => const FriendsPage());
    c.route(
      '/follows',
      child: (context, state) => const PersonFollowsPage(),
    );
  },
);
