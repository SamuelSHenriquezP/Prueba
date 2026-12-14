import 'dart:convert';
import 'dart:math' as math;

enum Sign {
  morning('Buenos días'),
  hunger('Hambre');

  const Sign(this.label);
  final String label;
}

typedef Point = ({double x, double y, double z});

/// Coordinates in the upright, unmirrored image, with anatomical hand labels.
final class Frame {
  const Frame(this.time, this.body, this.left, this.right, {this.armAndHead});

  final int time;
  // Nose, left/right shoulders, left/right wrists. Each pair is in body units.
  final List<double> body;
  // Wrist in body units, followed by points 1–20 relative to the palm.
  final List<double>? left;
  final List<double>? right;
  // Left/right elbows in body units, followed by head roll.
  final List<double?>? armAndHead;

  bool get hasHand => left != null || right != null;

  static Frame? normalize(
    int time, {
    required double aspect,
    required List<Point> pose,
    required List<Point> left,
    required List<Point> right,
    Set<int> obscuredPose = const {},
  }) {
    if (pose.length < 17 || aspect <= 0) return null;
    final a = pose[11];
    final b = pose[12];
    final centerX = (a.x + b.x) / 2;
    final centerY = (a.y + b.y) / 2;
    final shoulderWidth = _length((a.x - b.x) * aspect, a.y - b.y);
    if (!shoulderWidth.isFinite || shoulderWidth < .035) return null;

    List<double> relative(Point p) => [
      (p.x - centerX) * aspect / shoulderWidth,
      (p.y - centerY) / shoulderWidth,
    ];
    final body = [
      for (final i in [0, 11, 12, 15, 16]) ...relative(pose[i]),
    ];
    if (body.any((v) => !v.isFinite)) return null;

    List<double>? hand(List<Point> points) {
      if (points.length != 21) return null;
      final wrist = points.first;
      final middle = points[9];
      final scale = _length((middle.x - wrist.x) * aspect, middle.y - wrist.y);
      if (!scale.isFinite || scale < .008) return null;
      final values = [
        ...relative(wrist),
        for (final point in points.skip(1)) ...[
          ((point.x - wrist.x) * aspect / scale).clamp(-4, 4).toDouble(),
          ((point.y - wrist.y) / scale).clamp(-4, 4).toDouble(),
          ((point.z - wrist.z) * aspect / scale).clamp(-4, 4).toDouble(),
        ],
      ];
      return values.every((v) => v.isFinite) ? values : null;
    }

    List<double?> elbow(int index) {
      final point = pose[index];
      if (obscuredPose.contains(index) ||
          !point.x.isFinite ||
          !point.y.isFinite) {
        return const [null, null];
      }
      return relative(point);
    }

    final leftEye = pose[2];
    final rightEye = pose[5];
    final eyeX = (leftEye.x - rightEye.x) * aspect;
    final eyeY = leftEye.y - rightEye.y;
    final eyeWidth = _length(eyeX, eyeY);
    final headRoll =
        obscuredPose.contains(2) ||
            obscuredPose.contains(5) ||
            !eyeWidth.isFinite ||
            eyeWidth < .008
        ? null
        : eyeY / eyeWidth;
    return Frame(
      time,
      body,
      hand(left),
      hand(right),
      armAndHead: [...elbow(13), ...elbow(14), headRoll],
    );
  }

  Frame atTime(int time) =>
      Frame(time, body, left, right, armAndHead: armAndHead);

  List<Object?> toJson() => [
    time,
    _rounded(body),
    _rounded(left),
    _rounded(right),
    if (armAndHead != null)
      [
        for (final v in armAndHead!)
          if (v == null) null else _round(v),
      ],
  ];

  factory Frame.fromJson(Object? value) {
    if (value is! List ||
        (value.length != 4 && value.length != 5) ||
        value[0] is! int) {
      throw const FormatException('Fotograma inválido');
    }
    List<double> vector(Object? data, int length) {
      if (data is! List ||
          data.length != length ||
          data.any((v) => v is! num || !v.isFinite)) {
        throw const FormatException('Coordenadas inválidas');
      }
      return [for (final v in data) (v as num).toDouble()];
    }

    List<double?>? extra;
    if (value.length == 5) {
      final data = value[4];
      if (data is! List ||
          data.length != 5 ||
          data.any((v) => v != null && (v is! num || !v.isFinite))) {
        throw const FormatException('Referencias de brazos y cabeza inválidas');
      }
      extra = [for (final v in data) (v as num?)?.toDouble()];
    }
    return Frame(
      value[0] as int,
      vector(value[1], 10),
      value[2] == null ? null : vector(value[2], 62),
      value[3] == null ? null : vector(value[3], 62),
      armAndHead: extra,
    );
  }
}

List<num>? _rounded(List<double>? values) => values?.map(_round).toList();

double _round(double v) => (v * 1000).round() / 1000;

double _length(double x, double y) => math.sqrt(x * x + y * y);

final class Example {
  const Example(this.sign, this.participant, this.repetition, this.frames);
  final Sign sign;
  final String participant;
  final String repetition;
  final List<Frame> frames;

  Map<String, Object> toJson() => {
    'sign': sign.label,
    'participant': participant,
    'repetition': repetition,
    'frames': [for (final frame in frames) frame.toJson()],
  };

  factory Example.fromJson(Map<String, dynamic> json) {
    final frames = (json['frames'] as List).map(Frame.fromJson).toList();
    if (frames.length < 5 ||
        !frames.any((frame) => frame.hasHand) ||
        List.generate(
          frames.length - 1,
          (i) => i,
        ).any((i) => frames[i].time >= frames[i + 1].time)) {
      throw const FormatException('Secuencia inválida');
    }
    return Example(
      Sign.values.firstWhere((sign) => sign.label == json['sign']),
      json['participant'] as String,
      json['repetition'] as String,
      frames,
    );
  }
}

List<Example> readExamples(String source) {
  final json = jsonDecode(source) as Map<String, dynamic>;
  if (json['version'] != 1) {
    throw const FormatException('Versión de plantillas incompatible');
  }
  return [
    for (final row in json['examples'] as List)
      Example.fromJson(row as Map<String, dynamic>),
  ];
}

Iterable<Example> readCaptureLines(Iterable<String> lines) => lines
    .where((line) => line.trim().isNotEmpty)
    .map((line) => Example.fromJson(jsonDecode(line) as Map<String, dynamic>));

List<Frame> sample(List<Frame> frames, {int limit = 32}) {
  if (frames.length <= limit) return frames;
  final first = frames.first.time;
  final span = frames.last.time - first;
  var index = 0;
  return List.generate(limit, (i) {
    final time = first + span * i / (limit - 1);
    while (index + 1 < frames.length &&
        (frames[index + 1].time - time).abs() <
            (frames[index].time - time).abs()) {
      index++;
    }
    return frames[index];
  }).fold(<Frame>[], (result, frame) {
    if (result.isEmpty || result.last.time != frame.time) result.add(frame);
    return result;
  });
}

double _rms(List<double> a, List<double> b, int start, int end) {
  var sum = 0.0;
  for (var i = start; i < end; i++) {
    final delta = a[i] - b[i];
    sum += delta * delta;
  }
  return math.sqrt(sum / (end - start));
}

double _handCost(List<double>? a, List<double>? b) {
  if (a == null && b == null) return 0;
  if (a == null || b == null) return .60;
  return .70 * _rms(a, b, 0, 2) + .30 * _rms(a, b, 2, a.length);
}

double _armAndHeadCost(Frame a, Frame b) {
  final wristCost = _rms(a.body, b.body, 6, 10);
  final poseCost = _rms(a.body, b.body, 0, 6);
  final first = a.armAndHead, second = b.armAndHead;
  if (first == null || second == null) return .11 * wristCost + .115 * poseCost;
  var elbowCost = 0.0;
  var count = 0;
  for (final i in [0, 2]) {
    final ax = first[i], ay = first[i + 1], bx = second[i], by = second[i + 1];
    if (ax == null || ay == null || bx == null || by == null) continue;
    elbowCost += _length(ax - bx, ay - by);
    count++;
  }
  final armCost = count == 0 ? wristCost : elbowCost / (count * math.sqrt2);
  final rollA = first[4], rollB = second[4];
  final headCost = rollA == null || rollB == null
      ? poseCost
      : (rollA - rollB).abs();
  return .05 * wristCost + .06 * armCost + .09 * poseCost + .025 * headCost;
}

/// Missing and newly visible hands do not count as hand movement.
double trackedHandMotion(Frame a, Frame b) =>
    .72 *
    ((a.left != null && b.left != null ? _handCost(a.left, b.left) : 0) +
        (a.right != null && b.right != null ? _handCost(a.right, b.right) : 0));

double frameDistance(Frame a, Frame b) =>
    _armAndHeadCost(a, b) +
    .72 * (_handCost(a.left, b.left) + _handCost(a.right, b.right));

double dtw(List<Frame> a, List<Frame> b) {
  if (a.isEmpty || b.isEmpty) return double.infinity;
  if (a.length > b.length) return dtw(b, a);
  // Bounded warping in relative time. Horizontal/vertical steps have a penalty.
  var previous = List.filled(b.length + 1, double.infinity)..[0] = 0;
  for (var i = 1; i <= a.length; i++) {
    final row = List.filled(b.length + 1, double.infinity);
    for (var j = 1; j <= b.length; j++) {
      if ((i / a.length - j / b.length).abs() > .32 + 1 / a.length) continue;
      final cost = frameDistance(a[i - 1], b[j - 1]);
      row[j] = math.min(
        previous[j - 1] + 2 * cost,
        math.min(previous[j], row[j - 1]) + cost + .015,
      );
    }
    previous = row;
  }
  return previous.last / (a.length + b.length);
}

final class Matcher {
  Matcher(
    List<Example> examples, {
    this.maxDistance = .46,
    this.minMargin = .05,
  }) : templates = {
         for (final sign in Sign.values)
           sign: [
             for (final e in examples.where((e) => e.sign == sign))
               sample(e.frames),
           ],
       };

  final Map<Sign, List<List<Frame>>> templates;
  final double maxDistance;
  final double minMargin;
  bool get ready => templates.values.every((group) => group.length >= 2);

  Map<Sign, double> scores(List<Frame> frames) {
    final input = sample(frames);
    return templates.map((sign, group) {
      final distances = [for (final template in group) dtw(input, template)]
        ..sort();
      return MapEntry(
        sign,
        distances.length < 2
            ? double.infinity
            : (distances[0] + distances[1]) / 2,
      );
    });
  }

  Sign? recognize(List<Frame> frames) {
    if (!ready || frames.length < 5 || !frames.any((f) => f.hasHand)) {
      return null;
    }
    final ranked = scores(frames).entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final best = ranked.first;
    final isMorning = best.key == Sign.morning;
    if (isMorning &&
        !frames.any(
          (f) =>
              (f.left != null && f.left![1] <= .25) ||
              (f.right != null && f.right![1] <= .25),
        )) {
      return null;
    }
    final distanceLimit = isMorning ? maxDistance + .26 : maxDistance;
    final requiredMargin = isMorning ? minMargin * 3 / 5 : minMargin;
    if (best.value > distanceLimit ||
        ranked.last.value - best.value < requiredMargin) {
      return null;
    }
    return best.key;
  }
}
