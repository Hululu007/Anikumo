import 'package:flutter/material.dart';

import 'package:anikumo/modules/danmaku/danmaku_module.dart';
import 'package:anikumo/services/danmaku/danmaku_word_cloud.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 304 (#10): 弹幕词云 sheet — high-frequency terms
/// of the current episode's loaded danmaku, sized by
/// count in warm sand. Tapping a word lists the danmaku
/// containing it; tapping one of those jumps playback
/// to its second.
class DanmakuWordCloudSheet extends StatefulWidget {
  const DanmakuWordCloudSheet({
    super.key,
    required this.entries,
    this.onSeekToSecond,
  });

  final List<DanmakuEntry> entries;
  final ValueChanged<double>? onSeekToSecond;

  @override
  State<DanmakuWordCloudSheet> createState() => _DanmakuWordCloudSheetState();
}

class _DanmakuWordCloudSheetState extends State<DanmakuWordCloudSheet> {
  String? _selectedWord;

  String _formatTime(double seconds) {
    final total = seconds.round();
    final minutes = total ~/ 60;
    final rest = total % 60;
    return '$minutes:${rest.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final words = danmakuWordCloud(widget.entries);
    final filtered = _selectedWord == null
        ? const <DanmakuEntry>[]
        : danmakuContaining(widget.entries, _selectedWord!);
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final maxCount = words.isEmpty ? 1 : words.first.count;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.8,
              ),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                shrinkWrap: true,
                children: [
                  Text(
                    S.t('弹幕词云'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    S.f('本集共 {} 条弹幕，点词看相关弹幕', [widget.entries.length]),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (words.isEmpty)
                    Text(
                      S.t('本集还没有加载到弹幕'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    )
                  else
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        for (final word in words)
                          InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => setState(
                              () => _selectedWord = _selectedWord == word.word
                                  ? null
                                  : word.word,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                color: _selectedWord == word.word
                                    ? ImmersivePalette.accent
                                    : ImmersivePalette.soft,
                              ),
                              child: Text(
                                '${word.word} ${word.count}',
                                style: TextStyle(
                                  fontSize: 12 + 12 * (word.count / maxCount),
                                  fontWeight: FontWeight.w600,
                                  color: _selectedWord == word.word
                                      ? ImmersivePalette.onAccent
                                      : ImmersivePalette.accent,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  if (_selectedWord != null) ...[
                    const SizedBox(height: 20),
                    Text(
                      S.f('含「{}」的弹幕 {} 条', [_selectedWord, filtered.length]),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final entry in filtered.take(100))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: Text(
                          _formatTime(entry.time),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: ImmersivePalette.accent,
                          ),
                        ),
                        title: Text(entry.message),
                        onTap: widget.onSeekToSecond == null
                            ? null
                            : () {
                                Navigator.of(context).pop();
                                widget.onSeekToSecond!(entry.time);
                              },
                      ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
