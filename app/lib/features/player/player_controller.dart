import 'dart:async';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class LocalPlayerController {
  LocalPlayerController(String filePath, int positionMs) : player = Player() {
    controller = VideoController(player);
    unawaited(
      player.open(
        Media(
          filePath,
          start: positionMs > 0 ? Duration(milliseconds: positionMs) : null,
        ),
        play: true,
      ),
    );
  }

  final Player player;
  late final VideoController controller;

  Future<void> dispose() => player.dispose();
}

class PlaybackProgress {
  PlaybackProgress(this._lastSavedMs);
  int _lastSavedMs;

  void save(int positionMs, void Function(int) persist) {
    // A newly opened or failed player can report zero before the resume seek.
    if (positionMs <= 0 || positionMs == _lastSavedMs) return;
    persist(positionMs);
    _lastSavedMs = positionMs;
  }
}

int seekTarget(int current, int delta, int duration) =>
    (current + delta).clamp(0, duration);
int resumeAt(int position, int? duration) =>
    duration != null && duration > 0 && position >= duration ? 0 : position;
