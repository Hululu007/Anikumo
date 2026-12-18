import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/glass/glass_surface.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/stats/weekly_report.dart';

/// Batch 304 (#22): 每周观影报告 card — this week vs
/// last week, top title, busiest hour, manga/novel
/// reading time, with a copy-as-text share action.
/// Empty weeks say so plainly.
class WeeklyReportCard extends StatelessWidget {
  const WeeklyReportCard({super.key, required this.report});

  final WeeklyReport report;

  String _duration(int minutes) => minutes >= 60
      ? S.f('{} 小时', [(minutes / 60).toStringAsFixed(1)])
      : S.f('{} 分钟', [minutes]);

  String _delta(int value, String unit) {
    if (value == 0) return S.t('与上周持平');
    return value > 0
        ? S.f('比上周多 {} {}', [value, unit])
        : S.f('比上周少 {} {}', [-value, unit]);
  }

  String _shareText() {
    final start = report.weekStart;
    final lines = <String>[
      S.f('Anikumo 每周观影报告（{} 月 {} 日起）', [start.month, start.day]),
      S.f('动漫 {} 集 · {} · 活跃 {} 天', [
        report.episodes,
        _duration(report.minutes),
        report.activeDays,
      ]),
      if (report.topTitle.isNotEmpty) S.f('看得最多：《{}》', [report.topTitle]),
      if (report.mangaSeconds > 0)
        S.f('漫画阅读 {}', [_duration(report.mangaSeconds ~/ 60)]),
      if (report.novelSeconds > 0)
        S.f('小说阅读 {}', [_duration(report.novelSeconds ~/ 60)]),
    ];
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassSurface(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                AnikumoIcons.insights_outlined,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                S.t('每周观影报告'),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (!report.isEmpty)
                TextButton(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _shareText()));
                    if (context.mounted) {
                      AnikumoDialog.showToast(
                        context: context,
                        message: S.t('周报已复制，去分享吧'),
                      );
                    }
                  },
                  child: Text(S.t('复制分享')),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (report.isEmpty)
            Text(
              S.t('本周还没有观看或阅读记录'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            )
          else ...[
            Text(
              S.f('动漫 {} 集 · {} · 活跃 {} 天', [
                report.episodes,
                _duration(report.minutes),
                report.activeDays,
              ]),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${_delta(report.episodesDelta, S.t('集'))} · '
              '${_delta(report.minutesDelta, S.t('分钟'))}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            if (report.topTitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(S.f('看得最多：《{}》', [report.topTitle])),
            ],
            if (report.busiestHour >= 0) ...[
              const SizedBox(height: 4),
              Text(
                S.f('最活跃时段：{} 点左右', [report.busiestHour]),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
            ],
            if (report.mangaSeconds > 0 || report.novelSeconds > 0) ...[
              const SizedBox(height: 4),
              Text(
                [
                  if (report.mangaSeconds > 0)
                    S.f('漫画阅读 {}', [_duration(report.mangaSeconds ~/ 60)]),
                  if (report.novelSeconds > 0)
                    S.f('小说阅读 {}', [_duration(report.novelSeconds ~/ 60)]),
                ].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
