import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/voice_command.dart';
import 'package:anikumo/services/search/voice_search.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 306 (#24): voice control sheet for the player.
///
/// Recognition reuses the B284 speech_to_text service;
/// parsing is the local rule set in voice_command.dart
/// （中/英/日）. The recognized text and the executed
/// action are both shown; unrecognized speech says so
/// and does nothing. Where recognition is unavailable
/// (desktop, no permission) the same parser backs a
/// text input, so the feature never dead-ends.
class VoiceControlSheet extends StatefulWidget {
  const VoiceControlSheet({super.key, required this.onCommand});

  /// Executes a parsed command; returns a human label
  /// of what happened for the feedback line.
  final Future<String> Function(VoiceCommand command) onCommand;

  static Future<void> show(
    BuildContext context, {
    required Future<String> Function(VoiceCommand command) onCommand,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => VoiceControlSheet(onCommand: onCommand),
    );
  }

  @override
  State<VoiceControlSheet> createState() => _VoiceControlSheetState();
}

class _VoiceControlSheetState extends State<VoiceControlSheet> {
  final _textController = TextEditingController();
  bool? _recognitionAvailable;
  bool _listening = false;
  String _heard = '';
  String _feedback = '';

  @override
  void initState() {
    super.initState();
    unawaited(_probe());
  }

  @override
  void dispose() {
    unawaited(VoiceSearchService.instance.cancelListening());
    _textController.dispose();
    super.dispose();
  }

  Future<void> _probe() async {
    final available = await VoiceSearchService.instance.isAvailable();
    if (mounted) setState(() => _recognitionAvailable = available);
  }

  Future<void> _run(String text) async {
    final command = parseVoiceCommand(text);
    if (!command.isKnown) {
      setState(() {
        _heard = text;
        _feedback = S.t('没听懂，试试：暂停、快进30秒、下一集、1.5倍速、关弹幕');
      });
      return;
    }
    final label = await widget.onCommand(command);
    if (!mounted) return;
    setState(() {
      _heard = text;
      _feedback = label;
    });
    AnikumoDialog.showToast(message: label);
  }

  Future<void> _toggleListening() async {
    final service = VoiceSearchService.instance;
    if (_listening) {
      await service.stopListening();
      if (mounted) setState(() => _listening = false);
      return;
    }
    setState(() {
      _listening = true;
      _heard = '';
      _feedback = S.t('正在听…');
    });
    service.onListeningDone = () {
      if (mounted) setState(() => _listening = false);
    };
    await service.startListening(
      onResult: (words, isFinal) {
        if (!mounted) return;
        setState(() => _heard = words);
        if (isFinal && words.trim().isNotEmpty) {
          setState(() => _listening = false);
          unawaited(_run(words));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = immersiveHomeTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF17171F),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(S.t('语音控制'), style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              S.t('可以说：播放、暂停、快进30秒、快退一分钟、下一集、上一集、1.5倍速、关弹幕、全屏、音量大一点'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (_recognitionAvailable ?? false)
              FilledButton.icon(
                onPressed: () => unawaited(_toggleListening()),
                icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_rounded),
                label: Text(_listening ? S.t('停止') : S.t('开始说话')),
              )
            else
              Text(
                S.t('这台设备用不了语音识别，可以直接打字输入指令。'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textController,
                    decoration: InputDecoration(hintText: S.t('输入指令，如：快进30秒')),
                    onSubmitted: (value) {
                      if (value.trim().isNotEmpty) {
                        unawaited(_run(value.trim()));
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    final value = _textController.text.trim();
                    if (value.isNotEmpty) unawaited(_run(value));
                  },
                  child: Text(S.t('执行')),
                ),
              ],
            ),
            if (_heard.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(S.f('听到：{}', [_heard]), style: theme.textTheme.bodyMedium),
            ],
            if (_feedback.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _feedback,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: ImmersivePalette.accent,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
