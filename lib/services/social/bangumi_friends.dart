import 'package:anikumo/request/clients/bangumi_client.dart';
import 'package:anikumo/request/config/api_endpoints.dart';

/// Batch 303 (#7): friends activity.
///
/// The v0 API has no friends endpoint (verified 404);
/// the next.bgm.tv p1 API serves the friend list at
/// GET /p1/users/{username}/friends (verified live).
/// Activity comes from each friend's public collections
/// (GET /v0/users/{username}/collections), whose
/// updated_at / rate / type are real signals — nothing
/// is invented when an endpoint returns nothing.

class BangumiFriend {
  const BangumiFriend({
    required this.id,
    required this.username,
    required this.nickname,
    required this.avatar,
    required this.sign,
  });

  final int id;
  final String username;
  final String nickname;
  final String avatar;
  final String sign;

  String get displayName => nickname.isNotEmpty ? nickname : username;

  static BangumiFriend? fromJson(dynamic value) {
    if (value is! Map) return null;
    final username = value['username']?.toString() ?? '';
    if (username.isEmpty) return null;
    var avatar = '';
    final rawAvatar = value['avatar'];
    if (rawAvatar is Map) {
      avatar = rawAvatar['medium']?.toString() ??
          rawAvatar['small']?.toString() ??
          rawAvatar['large']?.toString() ??
          '';
    }
    return BangumiFriend(
      id: value['id'] is num ? (value['id'] as num).toInt() : 0,
      username: username,
      nickname: value['nickname']?.toString() ?? '',
      avatar: avatar,
      sign: value['sign']?.toString() ?? '',
    );
  }
}

/// Pure: parses the p1 friends payload ({data: [...]}),
/// tolerating a bare list too.
List<BangumiFriend> parseBangumiFriends(dynamic data) {
  final list = data is Map ? data['data'] : data;
  if (list is! List) return const [];
  return [
    for (final entry in list) ?BangumiFriend.fromJson(entry),
  ];
}

class FriendActivity {
  const FriendActivity({
    required this.friend,
    required this.subjectId,
    required this.subjectName,
    required this.subjectImage,
    required this.collectionType,
    required this.rate,
    required this.updatedAt,
  });

  final BangumiFriend friend;
  final int subjectId;
  final String subjectName;
  final String subjectImage;

  /// Bangumi collection type: 1 想看 2 看过 3 在看
  /// 4 搁置 5 抛弃.
  final int collectionType;

  /// 0 = unrated.
  final int rate;
  final DateTime? updatedAt;
}

/// Pure: parses one friend's collections payload into
/// activity rows, newest first.
List<FriendActivity> parseFriendActivity(
  BangumiFriend friend,
  dynamic data,
) {
  final list = data is Map ? data['data'] : data;
  if (list is! List) return const [];
  final rows = <FriendActivity>[];
  for (final entry in list) {
    if (entry is! Map) continue;
    final subject = entry['subject'];
    final subjectId = entry['subject_id'] is num
        ? (entry['subject_id'] as num).toInt()
        : (subject is Map && subject['id'] is num
            ? (subject['id'] as num).toInt()
            : 0);
    if (subjectId == 0) continue;
    var name = '';
    var image = '';
    if (subject is Map) {
      name = (subject['name_cn']?.toString() ?? '').isNotEmpty
          ? subject['name_cn'].toString()
          : subject['name']?.toString() ?? '';
      final images = subject['images'];
      if (images is Map) {
        image = images['medium']?.toString() ??
            images['small']?.toString() ??
            images['common']?.toString() ??
            '';
      }
    }
    rows.add(
      FriendActivity(
        friend: friend,
        subjectId: subjectId,
        subjectName: name,
        subjectImage: image,
        collectionType:
            entry['type'] is num ? (entry['type'] as num).toInt() : 0,
        rate: entry['rate'] is num ? (entry['rate'] as num).toInt() : 0,
        updatedAt: DateTime.tryParse(entry['updated_at']?.toString() ?? ''),
      ),
    );
  }
  rows.sort((a, b) {
    final at = a.updatedAt;
    final bt = b.updatedAt;
    if (at == null && bt == null) return 0;
    if (at == null) return 1;
    if (bt == null) return -1;
    return bt.compareTo(at);
  });
  return rows;
}

/// Pure: merges per-friend rows into one feed, newest
/// first, capped.
List<FriendActivity> mergeFriendActivity(
  Iterable<List<FriendActivity>> perFriend, {
  int cap = 60,
}) {
  final all = [for (final rows in perFriend) ...rows];
  all.sort((a, b) {
    final at = a.updatedAt;
    final bt = b.updatedAt;
    if (at == null && bt == null) return 0;
    if (at == null) return 1;
    if (bt == null) return -1;
    return bt.compareTo(at);
  });
  return all.length <= cap ? all : all.sublist(0, cap);
}

abstract final class BangumiFriendsService {
  /// How many friends' collections are read for the
  /// activity feed (the friend list itself is whole).
  static const int activityFriendCap = 12;

  static Future<List<BangumiFriend>> fetchFriends(String username) async {
    final data = await BangumiClient.instance.get(
      '${ApiEndpoints.bangumiAPINextDomain}/p1/users/'
      '${Uri.encodeComponent(username)}/friends',
    );
    return parseBangumiFriends(data);
  }

  /// Recent activity across [friends]; a friend whose
  /// collections fail to load is skipped, not fatal.
  static Future<List<FriendActivity>> fetchActivity(
    List<BangumiFriend> friends,
  ) async {
    final targets = friends.take(activityFriendCap).toList();
    final perFriend = await Future.wait([
      for (final friend in targets)
        () async {
          try {
            final data = await BangumiClient.instance.get(
              '${ApiEndpoints.bangumiAPIDomain}/v0/users/'
              '${Uri.encodeComponent(friend.username)}/collections',
              queryParameters: {
                'subject_type': 2,
                'limit': 5,
                'offset': 0,
              },
            );
            return parseFriendActivity(friend, data);
          } catch (_) {
            return const <FriendActivity>[];
          }
        }(),
    ]);
    return mergeFriendActivity(perFriend);
  }
}
