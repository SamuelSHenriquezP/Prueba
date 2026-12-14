import 'dart:convert';
import 'dart:io';

import 'package:senas/recognition.dart';
import 'package:senas/segmenter.dart';

const _labels = {'0001': Sign.morning, '0019': Sign.hunger};
const _training = {'0000', '0001'};
const _calibration = {'0002'};
const _test = {'0003', '0004'};

void main(List<String> args) {
  if (args.length != 4 ||
      !['calibrate', 'test', 'pack', 'pack-all'].contains(args[1])) {
    stderr.writeln(
      'Uso: dart run tool/lsc50.dart <LANDMARKS> <calibrate|test|pack|pack-all> '
      '<distancia> <margen>\n'
      'Los comandos pack y pack-all escriben el JSON en stdout.',
    );
    exitCode = 64;
    return;
  }
  final (root, action) = (args[0], args[1]);
  final regions = [
    '$root/BODY_LANDMARKS',
    '$root/HANDS_LANDMARKS/LEFT_HAND_LANDMARKS',
    '$root/HANDS_LANDMARKS/RIGHT_HAND_LANDMARKS',
  ];
  final maxDistance = double.parse(args[2]);
  final minMargin = double.parse(args[3]);
  final examples = <Example>[];
  final validation = <(Sign, String, List<List<Frame>>)>[];
  final packAll = action == 'pack-all';
  final trainingSet = packAll
      ? {..._training, ..._calibration, ..._test}
      : _training;
  final ids = action == 'calibrate' ? _calibration : _test;
  for (final (id, sign) in _labels.entries.map((e) => (e.key, e.value))) {
    for (final participant in [
      ...trainingSet,
      if (action != 'pack' && !packAll) ...ids,
    ]) {
      for (final repetition in ['0000', '0001', '0002', '0003']) {
        final tag = '${id}_${participant}_$repetition';
        final body = _read('${regions[0]}/$tag.csv', 33);
        final left = _read('${regions[1]}/$tag.csv', 21);
        final right = _read('${regions[2]}/$tag.csv', 21);
        final segmenter = MotionSegmenter();
        final segments = <List<Frame>>[];
        for (final index in body.keys) {
          final time = (index * 1000 / 24).round();
          final frame = Frame.normalize(
            time,
            aspect: 1920 / 1080,
            pose: body[index]!,
            left: left[index] ?? const [],
            right: right[index] ?? const [],
          );
          final segment = segmenter.add(time, frame);
          if (segment != null && segment.isNotEmpty) segments.add(segment);
        }
        final last = segmenter.endClip();
        if (last != null && last.isNotEmpty) segments.add(last);
        if (trainingSet.contains(participant)) {
          if (segments.isEmpty) {
            stderr.writeln('Sin segmento para entrenar: $tag');
            continue;
          }
          segments.sort(
            (a, b) => (b.last.time - b.first.time).compareTo(
              a.last.time - a.first.time,
            ),
          );
          final frames = sample(segments.first);
          final start = frames.first.time;
          examples.add(
            Example(sign, participant, repetition, [
              for (final f in frames) f.atTime(f.time - start),
            ]),
          );
        } else {
          validation.add((sign, tag, segments));
        }
      }
    }
  }
  final matcher = Matcher(
    examples,
    maxDistance: maxDistance,
    minMargin: minMargin,
  );
  if (!matcher.ready) throw StateError('Faltan plantillas válidas.');
  if (action == 'pack' || packAll) {
    stdout.writeln(jsonEncode({'version': 1, 'examples': examples}));
    return;
  }
  for (final sign in Sign.values) {
    var correct = 0;
    var rejected = 0;
    var confused = 0;
    var duplicates = 0;
    for (final (_, tag, segments) in validation.where((e) => e.$1 == sign)) {
      final labels = segments.map(matcher.recognize).nonNulls.toList();
      if (labels.isEmpty) {
        rejected++;
      } else {
        if (labels.first == sign) {
          correct++;
        } else {
          confused++;
        }
        duplicates += labels.length - 1;
      }
      final scores = segments
          .map(
            (segment) => matcher
                .scores(segment)
                .values
                .map((score) => score.toStringAsFixed(3))
                .join('/'),
          )
          .join(' ');
      stdout.writeln(
        '$tag · ${labels.map((label) => label.label).join(', ')} '
        '· ${segments.length} segmentos · $scores',
      );
    }
    stdout.writeln(
      '${sign.label} · $correct aciertos · $confused confusiones · '
      '$rejected rechazos · $duplicates salidas adicionales · '
      '${examples.where((e) => e.sign == sign).length} plantillas',
    );
  }
}

Map<int, List<Point>> _read(String path, int count) {
  final lines = File(path).readAsLinesSync();
  final header = lines.first.split(',');
  final columns = [
    for (var i = 0; i < count; i++)
      [
        for (final axis in ['x', 'y', 'z'])
          header.indexOf('landmark_${i}_$axis'),
      ],
  ];
  if (columns.expand((row) => row).any((i) => i < 0)) {
    throw FormatException('Faltan columnas de landmarks en $path');
  }
  final frames = <int, List<Point>>{};
  for (final line in lines.skip(1).where((line) => line.isNotEmpty)) {
    final cols = line.split(',');
    final index = int.parse(cols.first);
    final coords = [
      for (final column in columns)
        [for (final i in column) double.tryParse(cols[i])],
    ];
    if (coords.expand((row) => row).any((v) => v == null || !v.isFinite) ||
        coords.every((row) => row.every((value) => value == 0))) {
      continue;
    }
    frames[index] = [
      for (final row in coords) (x: row[0]!, y: row[1]!, z: row[2]!),
    ];
  }
  return frames;
}
