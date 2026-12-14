import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide Matcher;
import 'package:mediapipe_vision/mediapipe_vision.dart';
import 'package:senas/holistic_frame.dart';
import 'package:senas/recognition.dart';
import 'package:senas/segmenter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Evalúa videos RGB de LSC50 con Holistic y DTW', () async {
    const root = String.fromEnvironment('LSC50_RGB');
    if (root.isEmpty) throw StateError('Indica LSC50_RGB.');
    const library = String.fromEnvironment('LSC50_TEMPLATES');
    const fps = int.fromEnvironment('LSC50_FPS', defaultValue: 12);
    if (library.isEmpty) throw StateError('Indica LSC50_TEMPLATES.');
    final matcher = Matcher(readExamples(File(library).readAsStringSync()));
    final model = await rootBundle.load(
      'assets/mediapipe/${VisionModels.holisticLandmarker.sha256}',
    );
    final evaluatedClips = RegExp(r'^(0001|0019)_000[234]_000[01]\.avi$');
    final clips =
        Directory(root)
            .listSync()
            .whereType<File>()
            .where((file) => evaluatedClips.hasMatch(file.uri.pathSegments.last))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    expect(clips, hasLength(12));
    var correct = 0, rejected = 0, confused = 0, extra = 0;
    for (final clip in clips) {
      final name = clip.uri.pathSegments.last;
      final expected = name.startsWith('0001_') ? Sign.morning : Sign.hunger;
      final video = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-i',
        clip.path,
        '-vf',
        'scale=640:360,fps=$fps',
        '-pix_fmt',
        'rgb24',
        '-f',
        'rawvideo',
        '-',
      ], stdoutEncoding: null);
      if (video.exitCode != 0) throw StateError(video.stderr.toString());
      final bytes = Uint8List.fromList(video.stdout as List<int>);
      const frameSize = 640 * 360 * 3;
      final task = await HolisticLandmarker.create(
        HolisticLandmarkerOptions(
          modelBytes: Uint8List.sublistView(model),
          runningMode: RunningMode.liveStream,
        ),
      );
      final stream = StreamIterator(task.results);
      final segmenter = MotionSegmenter();
      final segments = <List<Frame>>[];
      var tracked = 0;
      try {
        for (var f = 0; (f + 1) * frameSize <= bytes.length; f++) {
          final time = (f * 1000 / fps).round();
          final pending = stream.moveNext();
          task.detectAsync(
            VisionImage.fromPixels(
              pixels: Uint8List.sublistView(
                bytes,
                f * frameSize,
                (f + 1) * frameSize,
              ),
              width: 640,
              height: 360,
              format: VisionPixelFormat.rgb,
            ),
            timestampMilliseconds: time,
          );
          if (!await pending.timeout(const Duration(seconds: 10))) {
            throw StateError('El stream de Holistic terminó.');
          }
          final frame = readHolisticFrame(stream.current)?.features;
          if (frame?.hasHand == true) tracked++;
          final segment = segmenter.add(time, frame);
          if (segment != null && segment.isNotEmpty) segments.add(segment);
        }
        final last = segmenter.endClip();
        if (last != null && last.isNotEmpty) segments.add(last);
      } finally {
        await stream.cancel();
        await task.dispose();
      }
      final labels = segments.map(matcher.recognize).nonNulls.toList();
      if (labels.isEmpty) {
        rejected++;
      } else {
        if (labels.first == expected) {
          correct++;
        } else {
          confused++;
        }
        extra += labels.length - 1;
      }
      final scores = segments
          .map(
            (s) => matcher
                .scores(s)
                .values
                .map((v) => v.toStringAsFixed(3))
                .join('/'),
          )
          .join(' ');
      stdout.writeln(
        '$name · ${labels.map((l) => l.label).join(", ")} · '
        '${segments.length} segmentos · $tracked/${bytes.length ~/ frameSize} cuadros con manos · $scores',
      );
    }
    stdout.writeln(
      'RGB: $correct aciertos, $confused confusiones, '
      '$rejected rechazos, $extra salidas adicionales.',
    );
  }, timeout: const Timeout(Duration(minutes: 12)));
}
