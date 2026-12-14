import 'package:flutter_test/flutter_test.dart' hide Matcher;
import 'package:senas/recognition.dart';
import 'package:senas/segmenter.dart';

Frame frame(int time, double x, {double shape = 0}) {
  return Frame(time, List.filled(10, 0), [
    x,
    0,
    ...List.filled(60, shape),
  ], null);
}

List<Frame> trace(double direction, {int count = 14, double shape = 0}) =>
    List.generate(
      count,
      (i) => frame(i * 50, direction * i / (count - 1), shape: shape),
    );

Matcher matcher() => Matcher([
  Example(Sign.morning, 'A', '1', trace(1.35)),
  Example(Sign.morning, 'B', '1', trace(1.38)),
  Example(Sign.hunger, 'A', '1', trace(-1.35)),
  Example(Sign.hunger, 'B', '1', trace(-1.38)),
]);

void main() {
  test('DTW compara trayectorias con distinta cadencia y rechaza vacíos', () {
    final standard = trace(1.35);
    final slower = trace(1.38, count: 22);
    expect(dtw(standard, standard), 0);
    expect(dtw(standard, slower), lessThan(.1));
    expect(dtw(standard, trace(-1.35)), greaterThan(.4));
    expect(dtw([], standard), double.infinity);
    expect(matcher().recognize([]), isNull);
  });

  test(
    'acepta ambas clases y rechaza distancia, ambigüedad o falta de datos',
    () {
      expect(matcher().recognize(trace(1.36)), Sign.morning);
      expect(matcher().recognize(trace(-1.36)), Sign.hunger);
      expect(matcher().recognize(trace(0, shape: 3)), isNull);
      expect(matcher().recognize(trace(0)), isNull);
      expect(Matcher([]).recognize(trace(1.36)), isNull);

      final ambiguous = Matcher([
        for (final sign in Sign.values)
          for (final participant in ['A', 'B'])
            Example(sign, participant, '1', trace(1.35)),
      ]);
      expect(ambiguous.recognize(trace(1.35)), isNull);
    },
  );

  test('quietud, pérdida y falta de manos no producen una seña', () {
    final detector = MotionSegmenter();
    for (var t = 0; t <= 2000; t += 50) {
      expect(detector.add(t, t % 100 == 0 ? frame(t, 0) : null), isNull);
    }
    expect(detector.phase, MotionPhase.idle);

    final broken = MotionSegmenter();
    List<Frame>? result;
    for (var t = 0; t <= 1400; t += 50) {
      result = broken.add(t, t <= 200 ? frame(t, -t / 180) : null) ?? result;
    }
    expect(result, isEmpty);
    expect(broken.phase, MotionPhase.idle);
  });

  test('tolera variantes de Buenos días con distancia y margen acotados', () {
    final detector = matcher();
    final similarMorning = trace(1.36, shape: 3.1);
    expect(
      detector.scores(similarMorning)[Sign.morning],
      greaterThan(detector.maxDistance),
    );
    expect(detector.recognize(similarMorning), Sign.morning);
    expect(detector.recognize(trace(1.36, shape: 3.5)), isNull);
    expect(detector.recognize(trace(-1.36, shape: 3.1)), isNull);

    final closeMorning = trace(.085);
    final scores = detector.scores(closeMorning);
    final margin = scores[Sign.hunger]! - scores[Sign.morning]!;
    expect(margin, allOf(greaterThanOrEqualTo(.03), lessThan(.05)));
    expect(detector.recognize(closeMorning), Sign.morning);
    expect(detector.recognize(trace(-.085)), isNull);
    expect(detector.recognize(trace(0)), isNull);
  });

  test('emite una vez por ejecución y permite repetir la misma clase', () {
    final detector = MotionSegmenter();
    final output = <Sign?>[];
    for (var t = 0; t <= 7150; t += 50) {
      final x = switch (t) {
        <= 400 => 0.0,
        <= 1050 => -(t - 400) * 1.35 / 650,
        <= 2050 => -1.35,
        <= 2700 => -1.35 + (t - 2050) * 1.35 / 650,
        <= 3650 => 0.0,
        <= 4300 => -(t - 3650) * 1.35 / 650,
        <= 5350 => -1.35,
        <= 6000 => -1.35 + (t - 5350) * 1.35 / 650,
        _ => 0.0,
      };
      // Lowering the hand exits the frame and rearms the real pipeline.
      final down = (t > 1900 && t <= 3650) || t > 5200;
      final result = detector.add(
        t,
        down ? Frame(t, List.filled(10, 0), null, null) : frame(t, x),
      );
      if (result != null) output.add(matcher().recognize(result));
    }
    expect(output, [Sign.hunger, Sign.hunger]);
  });

  test('tolera una pausa interna corta y rechaza un movimiento distinto', () {
    final detector = MotionSegmenter();
    final outputs = <List<Frame>>[];
    for (var t = 0; t <= 2400; t += 50) {
      final x = switch (t) {
        <= 300 => 0.0,
        <= 650 => (t - 300) / 175,
        <= 1000 => 2.0,
        <= 1400 => 2.0 - (t - 1000) / 200,
        _ => 0.0,
      };
      final segment = detector.add(t, frame(t, x, shape: 3));
      if (segment != null) outputs.add(segment);
    }
    expect(outputs, hasLength(1));
    expect(outputs.single, isNotEmpty);
    expect(matcher().recognize(outputs.single), isNull);
  });

  test(
    'usa los codos y la inclinación con compatibilidad de capturas antiguas',
    () {
      final old = frame(0, .3);
      final first = Frame(
        old.time,
        old.body,
        old.left,
        old.right,
        armAndHead: [.3, .4, null, null, .2],
      );
      final second = Frame(
        old.time,
        old.body,
        old.left,
        old.right,
        armAndHead: [.3, -.4, null, null, -.2],
      );
      expect(frameDistance(first, old), 0);
      expect(frameDistance(first, second), greaterThan(.04));
      expect(Frame.fromJson(old.toJson()).armAndHead, isNull);
      expect(
        Frame.fromJson(first.atTime(500).toJson()).armAndHead,
        first.armAndHead,
      );
    },
  );

  test(
    'un giro de cabeza y una mano que aparece quieta no disparan la captura',
    () {
      final detector = MotionSegmenter();
      for (var t = 0; t <= 2100; t += 100) {
        final features = frame(t, 0);
        expect(
          detector.add(
            t,
            Frame(
              t,
              features.body,
              t ~/ 300 % 2 == 0 ? features.left : null,
              null,
              armAndHead: [0, 0, 0, 0, t / 1100 - 1],
            ),
          ),
          isNull,
        );
      }
      expect(detector.phase, MotionPhase.idle);
    },
  );

  test('completa una seña a 8 FPS con un cuadro perdido', () {
    final detector = MotionSegmenter();
    final results = <List<Frame>>[];
    for (var t = 0; t <= 2500; t += 125) {
      final displacement = ((t - 375) / 750).clamp(0.0, 1.0) * -1.35;
      final segment = detector.add(t, t == 750 ? null : frame(t, displacement));
      if (segment != null) results.add(segment);
    }
    expect(results, hasLength(1));
    expect(matcher().recognize(results.single), Sign.hunger);
  });
}
