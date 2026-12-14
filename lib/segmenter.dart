import 'dart:collection';

import 'recognition.dart';

enum MotionPhase { idle, recording, resting }

final class MotionSegmenter {
  final _recent = Queue<Frame>();
  final _segment = <Frame>[];
  MotionPhase phase = MotionPhase.idle;
  int? _lastHand;
  int _motion = 0;
  int _start = 0;
  int _possibleStart = 0;
  int _startHits = 0;
  int _attempted = 0;

  /// Returns a segment once. Passing null signals missing body tracking.
  List<Frame>? add(int time, Frame? frame) {
    while (_recent.isNotEmpty && time - _recent.first.time > 380) {
      _recent.removeFirst();
    }
    final motion = _isMoving(time, frame);
    if (frame != null) _recent.addLast(frame);
    final hasHand = frame?.hasHand == true;
    final previousHand = _lastHand;
    if (hasHand) _lastHand = time;
    final lost = previousHand != null && time - previousHand >= 430 && !hasHand;
    if (motion) _motion = time;

    switch (phase) {
      case MotionPhase.idle:
        if (time - _possibleStart > 320) _startHits = 0;
        if (!motion) return null;
        if (_startHits == 0) _possibleStart = time;
        _startHits++;
        if (_startHits < 2 || time - _possibleStart < 45) return null;
        _startHits = 0;
        _start = _possibleStart;
        _segment.addAll(_recent.where((f) => f.time >= _start - 240));
        _attempted = _segment.length;
        phase = MotionPhase.recording;
        return null;

      case MotionPhase.recording:
        _attempted++;
        if (frame != null) _segment.add(frame);
        final tooLong = time - _start >= 4800;
        if (!tooLong && !lost && time - _motion < 650) return null;
        return _close(tooLong);

      case MotionPhase.resting:
        if (!motion && (lost || (frame != null && time - _motion >= 500))) {
          phase = MotionPhase.idle;
        }
        return null;
    }
  }

  bool _isMoving(int time, Frame? frame) {
    if (frame == null || !frame.hasHand) return false;
    Frame? anchor;
    for (final earlier in _recent) {
      final elapsed = time - earlier.time;
      if (elapsed < 130) break;
      final sameHand =
          (earlier.left != null && frame.left != null) ||
          (earlier.right != null && frame.right != null);
      if (sameHand) anchor = earlier;
    }
    return anchor != null && trackedHandMotion(anchor, frame) >= .072;
  }

  /// A prerecorded clip has a definite end even if no rest frames follow it.
  List<Frame>? endClip() =>
      phase == MotionPhase.recording ? _close(false) : null;

  List<Frame> _close(bool tooLong) {
    final useful = _segment.where((f) => f.time <= _motion + 140).toList();
    final tracked = useful.where((f) => f.hasHand).length;
    final valid =
        !tooLong &&
        useful.length >= 5 &&
        _motion - _start >= 210 &&
        tracked >= 4 &&
        tracked >= useful.length * .50 &&
        _segment.length >= _attempted * .65;
    _segment.clear();
    _recent.clear();
    phase = tooLong ? MotionPhase.resting : MotionPhase.idle;
    return valid ? useful : const [];
  }
}
