/// Batch 306 (#24): voice control for the player.
///
/// Local rule-based parsing of Chinese / English /
/// Japanese commands — no cloud, no guessing: anything
/// unrecognized returns [VoiceCommand.unknown] and the
/// UI says it did not understand instead of acting.
/// Speech recognition itself reuses the B284
/// speech_to_text service; where recognition is
/// unavailable the same parser backs a text input box.
library;

enum VoiceCommandType {
  play,
  pause,
  togglePlay,
  seekForward,
  seekBackward,
  nextEpisode,
  previousEpisode,
  setSpeed,
  toggleDanmaku,
  toggleFullscreen,
  volumeUp,
  volumeDown,
  mute,
  unknown,
}

class VoiceCommand {
  const VoiceCommand(this.type, {this.seconds, this.speed, this.raw = ''});

  final VoiceCommandType type;

  /// Seek amount for seekForward/seekBackward.
  final int? seconds;

  /// Target rate for setSpeed.
  final double? speed;

  /// The recognized text, for visible feedback.
  final String raw;

  bool get isKnown => type != VoiceCommandType.unknown;
}

/// Chinese numerals that show up in spoken seeks
/// （快进三十秒 / 一分半）.
const Map<String, int> _zhNumerals = {
  '一': 1,
  '二': 2,
  '两': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '七': 7,
  '八': 8,
  '九': 9,
  '十': 10,
};

int? _parseZhNumber(String text) {
  if (text.isEmpty) return null;
  final digits = int.tryParse(text);
  if (digits != null) return digits;
  if (text == '半') return null; // handled by caller （半分钟）
  var total = 0;
  var current = 0;
  var seen = false;
  for (final ch in text.split('')) {
    if (ch == '十') {
      total += (current == 0 ? 1 : current) * 10;
      current = 0;
      seen = true;
    } else if (ch == '百') {
      total += (current == 0 ? 1 : current) * 100;
      current = 0;
      seen = true;
    } else if (_zhNumerals.containsKey(ch)) {
      current = _zhNumerals[ch]!;
      seen = true;
    } else {
      return null;
    }
  }
  return seen ? total + current : null;
}

/// Extracts a seek amount in seconds from [text]:
/// "30秒", "一分钟", "1分半", "90 seconds", "2 minutes",
/// "30秒進めて". Null when no amount is spoken (the
/// caller applies its default step).
int? parseSeekSeconds(String text) {
  final normalized = text.replaceAll(' ', '');
  // X分半 / X分钟半
  final minuteHalf = RegExp(
    r'([0-9一二两三四五六七八九十百]+)分(?:钟)?半',
  ).firstMatch(normalized);
  if (minuteHalf != null) {
    final minutes = _parseZhNumber(minuteHalf.group(1)!);
    if (minutes != null) return minutes * 60 + 30;
  }
  if (normalized.contains('半分钟') || normalized.contains('半分')) {
    return 30;
  }
  final minutes = RegExp(
    r'([0-9]+(?:\.[0-9]+)?)\s*(?:分钟|分|min(?:ute)?s?)',
  ).firstMatch(text.toLowerCase());
  final zhMinutes = RegExp(r'([一二两三四五六七八九十百]+)分钟').firstMatch(normalized);
  final seconds = RegExp(
    r'([0-9]+)\s*(?:秒|seconds?|secs?|s\b)',
  ).firstMatch(text.toLowerCase());
  final zhSeconds = RegExp(r'([一二两三四五六七八九十百]+)秒').firstMatch(normalized);
  var total = 0;
  var found = false;
  if (minutes != null) {
    total += (double.parse(minutes.group(1)!) * 60).round();
    found = true;
  } else if (zhMinutes != null) {
    final value = _parseZhNumber(zhMinutes.group(1)!);
    if (value != null) {
      total += value * 60;
      found = true;
    }
  }
  if (seconds != null) {
    total += int.parse(seconds.group(1)!);
    found = true;
  } else if (zhSeconds != null) {
    final value = _parseZhNumber(zhSeconds.group(1)!);
    if (value != null) {
      total += value;
      found = true;
    }
  }
  return found && total > 0 ? total : null;
}

/// Parses one recognized utterance into a command.
/// Order matters: specific phrases （下一集） before
/// generic ones （播放）.
VoiceCommand parseVoiceCommand(String rawText) {
  final raw = rawText.trim();
  // Note: ASCII '.' survives — "1.5倍速" needs it.
  final text = raw.toLowerCase().replaceAll(RegExp(r'[。．!！?？,，]'), '');
  final compact = text.replaceAll(' ', '');
  VoiceCommand cmd(VoiceCommandType type, {int? seconds, double? speed}) =>
      VoiceCommand(type, seconds: seconds, speed: speed, raw: raw);

  bool has(List<String> needles) =>
      needles.any((n) => compact.contains(n) || text.contains(n));

  // Episode navigation first: 下一集 contains no play
  // verb, but "play next episode" does.
  if (has(['下一集', '下集', 'next episode', '次の話', '次へ'])) {
    return cmd(VoiceCommandType.nextEpisode);
  }
  if (has(['上一集', '上集', 'previous episode', '前の話', '前へ'])) {
    return cmd(VoiceCommandType.previousEpisode);
  }
  if (has(['弹幕', 'danmaku', 'コメント'])) {
    return cmd(VoiceCommandType.toggleDanmaku);
  }
  if (has(['全屏', 'fullscreen', 'full screen', '全画面'])) {
    return cmd(VoiceCommandType.toggleFullscreen);
  }
  if (has(['静音', 'mute', 'ミュート'])) {
    return cmd(VoiceCommandType.mute);
  }
  if (has(['音量大', '大声', 'volume up', 'louder', '音量を上げ', '音量アップ'])) {
    return cmd(VoiceCommandType.volumeUp);
  }
  if (has(['音量小', '小声', 'volume down', 'quieter', '音量を下げ', '音量ダウン'])) {
    return cmd(VoiceCommandType.volumeDown);
  }
  // Speed: 倍速 / 1.5倍 / speed 2 / 速度を2倍
  if (has(['倍速', '倍', 'speed', '速度', '再生速度'])) {
    final match = RegExp(r'([0-9]+(?:\.[0-9]+)?)').firstMatch(text);
    final zh = RegExp(r'([一二两三四五六七八九十]+)倍').firstMatch(compact);
    double? speed;
    if (compact.contains('正常速度') || compact.contains('一倍')) {
      speed = 1;
    } else if (match != null) {
      speed = double.tryParse(match.group(1)!);
    } else if (zh != null) {
      speed = _parseZhNumber(zh.group(1)!)?.toDouble();
    }
    if (speed != null && speed >= 0.25 && speed <= 4) {
      return cmd(VoiceCommandType.setSpeed, speed: speed);
    }
    if (has(['倍速', 'speed'])) {
      return cmd(VoiceCommandType.unknown);
    }
  }
  // Seek: 快进/前进/forward/進めて and 快退/后退/back/戻して.
  final seekSeconds = parseSeekSeconds(raw);
  if (has(['快进', '前进', '往前', '向前', 'forward', 'skip ahead', '進めて', '早送り'])) {
    return cmd(VoiceCommandType.seekForward, seconds: seekSeconds);
  }
  if (has([
    '快退',
    '后退',
    '倒退',
    '往回',
    '回退',
    'backward',
    'rewind',
    'go back',
    '戻して',
    '巻き戻し',
  ])) {
    return cmd(VoiceCommandType.seekBackward, seconds: seekSeconds);
  }
  if (has(['暂停', '停一下', 'pause', 'stop', '一時停止', '止めて'])) {
    return cmd(VoiceCommandType.pause);
  }
  if (has(['播放', '继续', 'play', 'resume', '再生', '続けて'])) {
    return cmd(VoiceCommandType.play);
  }
  return cmd(VoiceCommandType.unknown);
}
