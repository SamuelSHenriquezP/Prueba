import 'dart:convert';
import 'dart:io';

import 'package:senas/recognition.dart';

void main(List<String> args) {
  if (args.length != 3 || !['pack', 'evaluate'].contains(args.first)) {
    stderr.writeln(
      'Uso: dart run tool/examples.dart <pack|evaluate> <capturas.jsonl> <P01,P02>',
    );
    exitCode = 64;
    return;
  }

  try {
    final ids = args[2].split(',').map((id) => id.trim()).toSet();
    final entries = readCaptureLines(File(args[1]).readAsLinesSync());
    final selected = <(String, Sign, String), Example>{};
    for (final example in entries) {
      if (ids.contains(example.participant)) {
        selected.putIfAbsent((
          example.participant,
          example.sign,
          example.repetition,
        ), () => example);
      }
    }
    final examples = selected.values.toList();
    final missing = ids.difference(examples.map((e) => e.participant).toSet());
    if (missing.isNotEmpty) {
      throw FormatException('Faltan participantes: ${missing.join(', ')}');
    }
    final file = File('assets/templates.json');
    if (args.first == 'pack') {
      if (!Matcher(examples).ready) {
        throw const FormatException(
          'Se necesitan al menos dos ejemplos por seña.',
        );
      }
      file.writeAsStringSync(jsonEncode({'version': 1, 'examples': examples}));
    } else {
      final training = readExamples(file.readAsStringSync());
      if (training.any((e) => ids.contains(e.participant))) {
        throw const FormatException(
          'La evaluación comparte participantes con las plantillas.',
        );
      }
      final matcher = Matcher(training);
      if (!matcher.ready) throw const FormatException('Faltan plantillas.');
      for (final sign in Sign.values) {
        final subset = examples.where((e) => e.sign == sign);
        var correct = 0;
        var rejected = 0;
        var confused = 0;
        for (final example in subset) {
          final result = matcher.recognize(example.frames);
          if (result == sign) {
            correct++;
          } else if (result == null) {
            rejected++;
          } else {
            confused++;
          }
          final scores = matcher
              .scores(example.frames)
              .entries
              .map(
                (entry) =>
                    '${entry.key.label}=${entry.value.toStringAsFixed(3)}',
              );
          stdout.writeln(
            '${example.participant}/${example.repetition} '
            '${sign.label} → ${result?.label ?? 'Sin coincidencia'} '
            '(${scores.join(', ')})',
          );
        }
        stdout.writeln(
          '${sign.label} · ${subset.length} intentos · $correct aciertos · '
          '$confused confusiones · $rejected rechazos',
        );
      }
    }
    for (final id in ids) {
      stdout.writeln(id);
      for (final sign in Sign.values) {
        stdout.writeln(
          '  ${sign.label} ${examples.where((e) => e.sign == sign && e.participant == id).length}',
        );
      }
    }
  } catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}
