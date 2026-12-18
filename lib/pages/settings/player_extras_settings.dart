import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/player_gesture_map.dart';
import 'package:anikumo/services/player/screenshot_watermark.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/subtitle_fonts.dart';

/// Batch 305: settings sections for #19 gesture map,
/// #20 subtitle font and #29 screenshot watermark,
/// kept out of the already-long player settings page.

String gestureLabel(PlayerGesture gesture) => S.t(switch (gesture) {
  PlayerGesture.doubleTapLeft => '双击左侧',
  PlayerGesture.doubleTapCenter => '双击中间',
  PlayerGesture.doubleTapRight => '双击右侧',
  PlayerGesture.longPress => '长按',
  PlayerGesture.verticalLeft => '左侧上下滑',
  PlayerGesture.verticalRight => '右侧上下滑',
  PlayerGesture.twoFingerTap => '双指点按',
});

String gestureActionLabel(PlayerGestureAction action) => S.t(switch (action) {
  PlayerGestureAction.none => '无',
  PlayerGestureAction.playPause => '播放 / 暂停',
  PlayerGestureAction.seekBack => '快退',
  PlayerGestureAction.seekForward => '快进',
  PlayerGestureAction.speedBoost => '按住加速',
  PlayerGestureAction.speedCycle => '切换倍速',
  PlayerGestureAction.brightness => '亮度',
  PlayerGestureAction.volume => '音量',
  PlayerGestureAction.screenshot => '截图',
  PlayerGestureAction.lock => '锁屏',
  PlayerGestureAction.nextEpisode => '下一集',
  PlayerGestureAction.danmakuToggle => '弹幕开关',
  PlayerGestureAction.fullscreen => '全屏',
});

class GestureMapSettingsSection extends StatefulWidget {
  const GestureMapSettingsSection({super.key});

  @override
  State<GestureMapSettingsSection> createState() =>
      _GestureMapSettingsSectionState();
}

class _GestureMapSettingsSectionState extends State<GestureMapSettingsSection> {
  Future<void> _change(
    PlayerGesture gesture,
    PlayerGestureAction action,
  ) async {
    final next = PlayerGestures.effectiveMap().withAction(gesture, action);
    if (next.conflicts().isNotEmpty) {
      AnikumoDialog.showToast(message: S.t('左右两侧不能调同一项，已保留原设置'));
      setState(() {});
      return;
    }
    await PlayerGestures.save(next);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final map = PlayerGestures.effectiveMap();
    final customized = PlayerGestures.customMap() != null;
    return SettingsSection(
      title: Text(S.t('手势自定义')),
      tiles: [
        SettingsTile(
          leading: AnikumoIcons.swipe_vertical_rounded,
          title: Text(S.t('手势映射')),
          description: Text(
            customized
                ? S.t('已自定义，下面的映射在播放器里生效')
                : S.t('未自定义时保持原有手势；改动任意一项后按下面映射生效'),
          ),
        ),
        for (final gesture in PlayerGesture.values)
          SettingsDropdownTile<PlayerGestureAction>(
            leading: AnikumoIcons.swipe_vertical_rounded,
            title: Text(gestureLabel(gesture)),
            value: map.actionFor(gesture),
            options: {
              for (final action in gestureActionsFor(gesture))
                action: gestureActionLabel(action),
            },
            fallbackLabel: gestureActionLabel(map.actionFor(gesture)),
            onChanged: (action) => _change(gesture, action),
          ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.timer_rounded,
          title: Text(S.t('手势快进快退秒数')),
          value: PlayerGestures.seekSeconds,
          options: {
            for (final seconds in const [5, 10, 15, 30, 60])
              seconds: S.f('{} 秒', [seconds]),
          },
          fallbackLabel: S.f('{} 秒', [PlayerGestures.seekSeconds]),
          onChanged: (seconds) async {
            await GStorage.putSetting<int>(
              SettingsKeys.playerGestureSeekSeconds,
              seconds,
            );
            setState(() {});
          },
        ),
        SettingsTile(
          leading: AnikumoIcons.settings_backup_restore_rounded,
          title: Text(S.t('恢复默认手势')),
          description: Text(S.t('清除自定义映射，回到原有手势行为')),
          onPressed: customized
              ? (_) async {
                  await PlayerGestures.reset();
                  setState(() {});
                }
              : null,
        ),
      ],
    );
  }
}

class WatermarkSettingsSection extends StatefulWidget {
  const WatermarkSettingsSection({super.key});

  @override
  State<WatermarkSettingsSection> createState() =>
      _WatermarkSettingsSectionState();
}

class _WatermarkSettingsSectionState extends State<WatermarkSettingsSection> {
  Widget _switch(String title, SettingKey<bool> key, {String? description}) {
    return SettingsTile.switchTile(
      leading: AnikumoIcons.image_rounded,
      title: Text(S.t(title)),
      description: description == null ? null : Text(S.t(description)),
      initialValue: readSettingOrDefault(key),
      onToggle: (value) async {
        await GStorage.putSetting<bool>(
          key,
          value ?? !readSettingOrDefault(key),
        );
        setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ScreenshotWatermarkSettings.fromStorage();
    return SettingsSection(
      title: Text(S.t('截图水印')),
      tiles: [
        _switch(
          '截图水印',
          SettingsKeys.screenshotWatermarkEnabled,
          description: '开启后截图保存与分享都带水印，默认关闭',
        ),
        if (settings.enabled) ...[
          _switch('显示应用名', SettingsKeys.screenshotWatermarkShowApp),
          _switch('显示作品名', SettingsKeys.screenshotWatermarkShowWork),
          _switch('显示时间', SettingsKeys.screenshotWatermarkShowTime),
          SettingsDropdownTile<String>(
            leading: AnikumoIcons.image_rounded,
            title: Text(S.t('水印位置')),
            value: settings.corner,
            options: {
              'topLeft': S.t('左上'),
              'topRight': S.t('右上'),
              'bottomLeft': S.t('左下'),
              'bottomRight': S.t('右下'),
            },
            fallbackLabel: S.t('右下'),
            onChanged: (value) async {
              await GStorage.putSetting<String>(
                SettingsKeys.screenshotWatermarkCorner,
                value,
              );
              setState(() {});
            },
          ),
          SettingsDropdownTile<double>(
            leading: AnikumoIcons.image_rounded,
            title: Text(S.t('水印不透明度')),
            value: settings.opacity,
            options: {
              0.5: S.t('低'),
              0.7: S.t('中'),
              0.85: S.t('高'),
              1.0: S.t('不透明'),
            },
            fallbackLabel: S.t('高'),
            onChanged: (value) async {
              await GStorage.putSetting<double>(
                SettingsKeys.screenshotWatermarkOpacity,
                value,
              );
              setState(() {});
            },
          ),
        ],
      ],
    );
  }
}

/// #20: subtitle font picker — system font plus the
/// shared imported catalog, with import/delete.
Future<void> showSubtitleFontDialog(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (context) => const _SubtitleFontDialog(),
  );
}

class _SubtitleFontDialog extends StatefulWidget {
  const _SubtitleFontDialog();

  @override
  State<_SubtitleFontDialog> createState() => _SubtitleFontDialogState();
}

class _SubtitleFontDialogState extends State<_SubtitleFontDialog> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on FormatException catch (e) {
      if (mounted) {
        AnikumoDialog.showToast(
          message: switch (e.message) {
            'size' => S.t('字体文件太大（上限 32MB）'),
            'extension' => S.t('只支持 ttf / otf 字体文件'),
            _ => S.t('字体文件无效，请选择有效的 ttf/otf 文件'),
          },
        );
      }
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('字体操作失败，请选择有效的 ttf/otf 文件'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() => _run(() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['ttf', 'otf'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes =
        file.bytes ??
        (file.path == null ? null : await File(file.path!).readAsBytes());
    if (bytes == null) throw const FormatException('invalid');
    final font = await SubtitleFonts.importBytes(file.name, bytes);
    await SubtitleFonts.select(font.family);
  });

  @override
  Widget build(BuildContext context) {
    final selected = SubtitleFonts.selected;
    return AlertDialog(
      title: Text(S.t('字幕字体')),
      content: SizedBox(
        width: 360,
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(S.t('系统字体')),
              trailing: selected.isEmpty
                  ? const Icon(AnikumoIcons.check_rounded)
                  : null,
              onTap: _busy ? null : () => _run(() => SubtitleFonts.select('')),
            ),
            for (final font in SubtitleFonts.list())
              ListTile(
                title: Text(
                  font.name,
                  style: TextStyle(fontFamily: font.family),
                ),
                leading: selected == font.family
                    ? const Icon(AnikumoIcons.check_rounded)
                    : null,
                onTap: _busy
                    ? null
                    : () => _run(() => SubtitleFonts.select(font.family)),
                trailing: IconButton(
                  tooltip: S.t('删除'),
                  icon: const Icon(AnikumoIcons.delete_outline_rounded),
                  onPressed: _busy
                      ? null
                      : () => _run(() => SubtitleFonts.remove(font.id)),
                ),
              ),
            if (_busy) const LinearProgressIndicator(),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : _import, child: Text(S.t('导入字体'))),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(S.t('关闭')),
        ),
      ],
    );
  }
}
