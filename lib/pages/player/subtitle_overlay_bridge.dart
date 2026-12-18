import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/player/subtitle_overlay.dart';

/// Batch 298 (#8): invisible bridge between the player's
/// subtitle stream and the Android floating subtitle
/// window. Paints nothing; while the toggle is on it
/// shows the native overlay and forwards each new line,
/// and hides it when the toggle flips off or the player
/// page goes away. A double-tap close on the native
/// window flips the toggle back off through
/// [SubtitleOverlay.onClosedByUser].
class SubtitleOverlayBridge extends StatefulWidget {
  const SubtitleOverlayBridge({super.key, required this.playerController});

  final PlayerController playerController;

  @override
  State<SubtitleOverlayBridge> createState() => _SubtitleOverlayBridgeState();
}

class _SubtitleOverlayBridgeState extends State<SubtitleOverlayBridge> {
  StreamSubscription<List<String>>? _subscription;
  bool _active = false;

  @override
  void initState() {
    super.initState();
    widget.playerController.subtitleOverlayEnabled
        .addListener(_onToggleChanged);
    SubtitleOverlay.onClosedByUser = () {
      widget.playerController.subtitleOverlayEnabled.value = false;
      unawaited(SubtitleOverlay.setEnabledInSettings(false));
    };
    _onToggleChanged();
  }

  @override
  void dispose() {
    widget.playerController.subtitleOverlayEnabled
        .removeListener(_onToggleChanged);
    if (SubtitleOverlay.onClosedByUser != null) {
      SubtitleOverlay.onClosedByUser = null;
    }
    unawaited(_subscription?.cancel() ?? Future<void>.value());
    if (_active) unawaited(SubtitleOverlay.hide());
    super.dispose();
  }

  void _onToggleChanged() {
    final enabled = widget.playerController.subtitleOverlayEnabled.value;
    if (enabled == _active) return;
    _active = enabled;
    if (!enabled) {
      unawaited(_subscription?.cancel() ?? Future<void>.value());
      _subscription = null;
      unawaited(SubtitleOverlay.hide());
      return;
    }
    final player = widget.playerController.playback.mediaPlayer;
    unawaited(SubtitleOverlay.show(
      subtitleOverlayText(player?.state.subtitle ?? const []),
    ));
    _subscription = player?.stream.subtitle.listen((lines) {
      unawaited(SubtitleOverlay.update(lines));
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
