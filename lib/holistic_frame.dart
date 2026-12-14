import 'package:mediapipe_vision/mediapipe_vision.dart';

import 'recognition.dart';

typedef HolisticFrame = ({
  int time,
  double aspect,
  List<Point> left,
  List<Point> right,
  Frame? features,
});

HolisticFrame? readHolisticFrame(
  HolisticLandmarkerResult result, {
  int rotation = 0,
}) {
  final time = result.timestampMilliseconds;
  if (time == null || result.imageWidth <= 0 || result.imageHeight <= 0) {
    return null;
  }
  final rotated = rotation % 180 != 0;
  final sensorAspect = result.imageWidth / result.imageHeight;
  final aspect = rotated ? 1 / sensorAspect : sensorAspect;

  Point upright(NormalizedLandmark point) {
    // MediaPipe reports coordinates in the sensor image before rotation.
    final (x, y) = switch (rotation) {
      90 => (1 - point.y, point.x),
      180 => (1 - point.x, 1 - point.y),
      270 => (point.y, 1 - point.x),
      _ => (point.x, point.y),
    };
    return (x: x, y: y, z: point.z * (rotated ? sensorAspect : 1));
  }

  final left = result.leftHandLandmarks.map(upright).toList();
  final right = result.rightHandLandmarks.map(upright).toList();
  final pose = result.poseLandmarks;
  bool visible(int i) {
    final point = pose[i];
    return (point.visibility ?? 1) >= .35 && (point.presence ?? 1) >= .35;
  }

  final features = pose.length >= 17 && [0, 11, 12].every(visible)
      ? Frame.normalize(
          time,
          aspect: aspect,
          pose: pose.map(upright).toList(),
          left: left,
          right: right,
          obscuredPose: {
            for (final i in [2, 5, 13, 14])
              if (!visible(i)) i,
          },
        )
      : null;
  return (
    time: time,
    aspect: aspect,
    left: left,
    right: right,
    features: features,
  );
}
