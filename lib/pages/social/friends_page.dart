import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/social/bangumi_friends.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 303 (#7): friends activity. Needs the Bangumi
/// login (the friend list is per-account); logged out
/// shows the guide instead of invented data.
class FriendsPage extends StatefulWidget {
  const FriendsPage({super.key});

  @override
  State<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends State<FriendsPage> {
  bool _loading = true;
  bool _loggedOut = false;
  String? _error;
  List<BangumiFriend> _friends = const [];
  List<FriendActivity> _activity = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final token =
        readSettingOrDefault(SettingsKeys.bangumiAccessToken).trim();
    if (token.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loggedOut = true;
      });
      return;
    }
    try {
      final user = await BangumiApi.getCurrentUser();
      final username = user?.username ?? '';
      if (username.isEmpty) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _loggedOut = true;
        });
        return;
      }
      final friends = await BangumiFriendsService.fetchFriends(username);
      final activity = await BangumiFriendsService.fetchActivity(friends);
      if (!mounted) return;
      setState(() {
        _friends = friends;
        _activity = activity;
        _loading = false;
        _loggedOut = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = S.t('好友动态加载失败，请检查网络后重试。');
      });
    }
  }

  String _typeLabel(int type) => switch (type) {
        1 => S.t('想看'),
        2 => S.t('看过'),
        3 => S.t('在看'),
        4 => S.t('搁置'),
        5 => S.t('抛弃'),
        _ => S.t('收藏'),
      };

  String _dateLabel(DateTime? at) {
    if (at == null) return '';
    final local = at.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }

  Future<void> _openSubject(int subjectId) async {
    final item = await BangumiApi.getBangumiInfoByID(subjectId);
    if (!mounted || item == null) return;
    context.pushNamed('/info/', arguments: item);
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('好友动态')),
              actions: [
                IconButton(
                  tooltip: S.t('刷新'),
                  onPressed: _loading ? null : _load,
                  icon: const Icon(AnikumoIcons.refresh_rounded),
                ),
              ],
            ),
            body: SafeArea(child: _body(theme)),
          );
        },
      ),
    );
  }

  Widget _body(ThemeData theme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loggedOut) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                S.t('登录后才能看好友动态。'),
                style: theme.textTheme.bodyLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => context.pushNamed('/settings/sync'),
                child: Text(S.t('去登录')),
              ),
            ],
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, style: theme.textTheme.bodyLarge),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _load,
                child: Text(S.t('重试')),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Text(
          S.f('好友（{}）', [_friends.length]),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        if (_friends.isEmpty)
          Text(S.t('暂无好友。'), style: theme.textTheme.bodyMedium)
        else
          SizedBox(
            height: 84,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _friends.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final friend = _friends[index];
                return SizedBox(
                  width: 60,
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: ImmersivePalette.soft,
                        backgroundImage: friend.avatar.isEmpty
                            ? null
                            : NetworkImage(friend.avatar),
                        child: friend.avatar.isEmpty
                            ? const Icon(AnikumoIcons.people_alt_rounded)
                            : null,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        friend.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: 24),
        Text(
          S.t('最近动态'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        if (_activity.isEmpty)
          Text(S.t('暂无好友动态。'), style: theme.textTheme.bodyMedium),
        for (final row in _activity)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: NetworkImgLayer(
                src: row.subjectImage,
                width: 45,
                height: 60,
                fit: BoxFit.cover,
              ),
            ),
            title: Text(
              row.subjectName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              [
                row.friend.displayName,
                _typeLabel(row.collectionType),
                if (row.rate > 0) S.f('评分 {}', [row.rate]),
                _dateLabel(row.updatedAt),
              ].where((s) => s.isNotEmpty).join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(
              AnikumoIcons.chevron_right_rounded,
              size: 18,
            ),
            onTap: () => _openSubject(row.subjectId),
          ),
      ],
    );
  }
}
