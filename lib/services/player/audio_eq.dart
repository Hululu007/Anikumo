import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';

/// Batch 273 (#52): the audio equalizer, expressed as
/// an mpv audio-filter chain. Five bands over the
/// classic `equalizer` filter; the chain always keeps
/// the player's baseline `scaletempo2` filter in front
/// (the playback controller sets it at creation for
/// high-rate playback), so enabling the EQ never costs
/// that behavior.
///
/// Gains are decibels in [-12, 12]. Everything here is
/// pure string building + a settings record, so the
/// exact filter text is unit-testable.
class AudioEqSettings {
  final bool enabled;
  final List<double> gains; // 5 bands

  const AudioEqSettings({required this.enabled, required this.gains});

  static const List<int> bandFrequencies = [60, 230, 910, 3600, 14000];

  static const AudioEqSettings flat = AudioEqSettings(
    enabled: false,
    gains: [0, 0, 0, 0, 0],
  );

  AudioEqSettings copyWith({bool? enabled, List<double>? gains}) =>
      AudioEqSettings(
        enabled: enabled ?? this.enabled,
        gains: gains ?? this.gains,
      );

  Map<String, dynamic> toJson() => {'on': enabled, 'g': gains};

  static AudioEqSettings fromJson(Map<String, dynamic> json) {
    final raw = json['g'];
    final gains = <double>[
      for (var i = 0; i < bandFrequencies.length; i++)
        if (raw is List && i < raw.length && raw[i] is num)
          (raw[i] as num).toDouble().clamp(-12, 12)
        else
          0,
    ];
    return AudioEqSettings(enabled: json['on'] == true, gains: gains);
  }

  static AudioEqSettings load() {
    try {
      final raw = GStorage.getSetting(SettingsKeys.audioEqJson);
      if (raw.isEmpty) return flat;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return fromJson(decoded.cast<String, dynamic>());
      }
    } catch (_) {}
    return flat;
  }

  static Future<void> save(AudioEqSettings settings) {
    return GStorage.putSetting(
      SettingsKeys.audioEqJson,
      jsonEncode(settings.toJson()),
    );
  }
}

/// Batch 299 (#23): voice enhancement — dialogue
/// clarity as two extra stages on the same `af` chain:
/// a presence-band lift where speech intelligibility
/// lives, then dynamic normalization so quiet lines
/// come up without loud scenes clipping. It composes
/// with the equalizer and the baseline tempo filter
/// (rate changes keep working), and the toggle is
/// persisted like the EQ record.
class VoiceEnhance {
  const VoiceEnhance._();

  /// The lavfi stages appended when the toggle is on.
  /// Kept as data so the exact filter text is testable.
  static const List<String> filterStages = [
    'equalizer=f=2500:width_type=o:width=2:g=4.0',
    'dynaudnorm=f=150:g=15:p=0.9:m=10',
  ];

  static bool load() {
    try {
      return GStorage.getSetting(SettingsKeys.voiceEnhanceEnabled);
    } catch (_) {
      return false;
    }
  }

  static Future<void> save(bool enabled) {
    return GStorage.putSetting(SettingsKeys.voiceEnhanceEnabled, enabled);
  }
}

/// The full `af` property value: baseline tempo filter
/// plus, when enabled, one equalizer stage per band
/// with a non-zero gain, plus the voice-enhancement
/// stages when [voiceEnhance] is on (batch 299).
String buildMpvAudioFilterChain(
  AudioEqSettings settings, {
  bool voiceEnhance = false,
}) {
  final parts = <String>['scaletempo2=max-speed=8'];
  if (settings.enabled) {
    for (var i = 0; i < AudioEqSettings.bandFrequencies.length; i++) {
      final gain = i < settings.gains.length ? settings.gains[i] : 0.0;
      if (gain == 0) continue;
      parts.add(
        'equalizer=f=${AudioEqSettings.bandFrequencies[i]}'
        ':width_type=o:width=2:g=${gain.toStringAsFixed(1)}',
      );
    }
  }
  if (voiceEnhance) {
    parts.addAll(VoiceEnhance.filterStages);
  }
  return parts.join(',');
}
