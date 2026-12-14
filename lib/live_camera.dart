import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mediapipe_vision/mediapipe_vision.dart';

import 'camera_frame.dart';
import 'holistic_frame.dart';
import 'recognition.dart';

const cameraActions = MethodChannel('co.senas.senas/actions');
typedef HandDrawing = ({List<Point> left, List<Point> right, double aspect});

final class LiveCamera {
  LiveCamera(this.onUpdate, this.onFrame);

  final VoidCallback onUpdate;
  final void Function(int, Frame?) onFrame;
  final hands = ValueNotifier<HandDrawing?>(null);
  CameraController? camera;
  HolisticLandmarker? _landmarker;
  StreamSubscription<HolisticLandmarkerResult>? _results;
  Future<void> _queue = Future.value();
  final _clock = Stopwatch();
  int _lastTimestamp = -1;
  int _generation = 0;
  bool _disposed = false;
  String? error;
  bool permissionDenied = false;
  bool get ready => camera?.value.isStreamingImages ?? false;

  void start() {
    final generation = ++_generation;
    error = null;
    permissionDenied = false;
    _queue = _queue.then((_) async {
      if (_disposed || generation != _generation || ready) return;
      try {
        final cameras = await availableCameras();
        if (_disposed || generation != _generation) return;
        final front = cameras.where(
          (c) => c.lensDirection == CameraLensDirection.front,
        );
        if (front.isEmpty) {
          error = 'Este dispositivo no tiene cámara frontal disponible.';
          return;
        }
        final controller = CameraController(
          front.first,
          ResolutionPreset.medium,
          enableAudio: false,
          imageFormatGroup: ImageFormatGroup.yuv420,
        );
        camera = controller;
        await controller.initialize();
        if (_disposed || generation != _generation) return;
        await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
        controller.addListener(() {
          final failure = controller.value.errorDescription;
          if (failure != null) {
            _streamFailed(generation, failure, StackTrace.current);
          }
        });
        final task = _landmarker = await HolisticLandmarker.create(
          HolisticLandmarkerOptions(
            model: VisionModels.holisticLandmarker,
            runningMode: RunningMode.liveStream,
          ),
        );
        if (_disposed || generation != _generation) return;
        // Portrait-up is locked. Sensor frames are unmirrored on Android.
        final rotation = front.first.sensorOrientation;
        _clock
          ..reset()
          ..start();
        _lastTimestamp = -1;
        _results = task.results.listen(
          (result) {
            if (_disposed || generation != _generation) return;
            _read(result, rotation);
          },
          onError: (Object failure, StackTrace stack) {
            _streamFailed(generation, failure, stack);
          },
        );
        await controller.startImageStream((image) {
          if (_disposed || generation != _generation) return;
          final time = math.max(_lastTimestamp + 1, _clock.elapsedMilliseconds);
          _lastTimestamp = time;
          try {
            task.detectAsync(
              VisionImage.deferred(() => visionImageFromCamera(image)),
              timestampMilliseconds: time,
              rotationDegrees: rotation,
            );
          } catch (failure, stack) {
            _streamFailed(generation, failure, stack);
          }
        });
      } catch (failure, stack) {
        debugPrint('Señas • cámara: $failure\n$stack');
        if (failure is CameraException &&
            failure.code.startsWith('CameraAccessDenied')) {
          permissionDenied = true;
          error =
              'Permite el acceso a la cámara frontal en los ajustes de Señas.';
        } else {
          error = 'No se pudo iniciar la cámara.';
        }
        await _release();
      } finally {
        if (!_disposed && generation == _generation) onUpdate();
      }
    });
  }

  void _streamFailed(int generation, Object failure, StackTrace stack) {
    if (generation != _generation || _disposed) return;
    debugPrint('Señas • fotogramas: $failure\n$stack');
    error = 'Se interrumpió la lectura de la cámara.';
    stop();
    onUpdate();
  }

  void _read(HolisticLandmarkerResult result, int rotation) {
    final frame = readHolisticFrame(result, rotation: rotation);
    if (frame == null) return;
    hands.value = (left: frame.left, right: frame.right, aspect: frame.aspect);
    onFrame(frame.time, frame.features);
  }

  void stop() {
    ++_generation;
    if (!_disposed) hands.value = null;
    _queue = _queue.then((_) => _release());
  }

  Future<void> _release() async {
    final cameraToClose = camera;
    final task = _landmarker;
    final results = _results;
    camera = null;
    _results = null;
    _landmarker = null;
    try {
      await cameraToClose?.dispose();
    } catch (failure) {
      debugPrint('Señas • cerrar cámara: $failure');
    }
    try {
      await results?.cancel();
      await task?.dispose();
    } catch (failure) {
      debugPrint('Señas • cerrar MediaPipe: $failure');
    }
  }

  void dispose() {
    _disposed = true;
    stop();
    hands.dispose();
  }
}

class HandOverlay extends CustomPainter {
  HandOverlay(this.hands) : super(repaint: hands);

  final ValueNotifier<HandDrawing?> hands;
  static const chains = [
    [0, 1, 2, 3, 4],
    [0, 5, 6, 7, 8],
    [5, 9, 10, 11, 12],
    [9, 13, 14, 15, 16],
    [13, 17, 18, 19, 20],
    [17, 0],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    final drawing = hands.value;
    if (drawing == null) return;
    final (:left, :right, :aspect) = drawing;
    // Use the same centered cover geometry as the gallery preview overlay.
    final height = math.max(size.height, size.width / aspect);
    final width = height * aspect;
    Offset map(Point point) => Offset(
      (1 - point.x) * width + (size.width - width) / 2,
      point.y * height + (size.height - height) / 2,
    );
    for (final hand in [left, right]) {
      if (hand.length != 21 ||
          hand.any((p) => !p.x.isFinite || !p.y.isFinite)) {
        continue;
      }
      for (final chain in chains) {
        final origin = map(hand[chain.first]);
        // Mirror only the drawing. The Android preview already mirrors itself.
        path.moveTo(origin.dx, origin.dy);
        for (final i in chain.skip(1)) {
          final point = map(hand[i]);
          path.lineTo(point.dx, point.dy);
        }
      }
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 3.2
      ..color = const Color(0xAA102B28);
    canvas.drawPath(path, paint);
    paint
      ..strokeWidth = 1.35
      ..color = const Color(0xFFD7F9EF);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(HandOverlay oldDelegate) => hands != oldDelegate.hands;
}
