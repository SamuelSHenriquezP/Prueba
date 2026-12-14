import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'live_camera.dart';
import 'recognition.dart';
import 'segmenter.dart';

const _captureMode = bool.fromEnvironment('CAPTURA');
const _ivory = Color(0xFFF8F5EB);
const _ink = Color(0xFF202623);
const _green = Color(0xFF215C53);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  List<Example> examples = [];
  try {
    examples = readExamples(
      await rootBundle.loadString('assets/templates.json'),
    );
  } catch (error, stack) {
    debugPrint('Señas • plantillas: $error\n$stack');
  }
  if (_captureMode) {
    try {
      final stored = await cameraActions.invokeMethod<String>('readExamples');
      final combined = {
        for (final example in [
          ...examples,
          ...readCaptureLines(const LineSplitter().convert(stored ?? '')),
        ])
          (example.participant, example.sign, example.repetition): example,
      };
      examples = combined.values.toList();
    } catch (error, stack) {
      debugPrint('Señas • capturas guardadas: $error\n$stack');
    }
  }
  runApp(SenasApp(examples: examples));
}

class SenasApp extends StatelessWidget {
  const SenasApp({super.key, required this.examples});
  final List<Example> examples;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Señas',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: _green, surface: _ivory),
      scaffoldBackgroundColor: _ivory,
    ),
    home: _SignScreen(examples: examples),
  );
}

class _SignScreen extends StatefulWidget {
  const _SignScreen({required this.examples});
  final List<Example> examples;

  @override
  State<_SignScreen> createState() => _SignScreenState();
}

class _SignScreenState extends State<_SignScreen> with WidgetsBindingObserver {
  late final LiveCamera _live;
  late final List<Example> _examples = [...widget.examples];
  late Matcher _matcher = Matcher(_examples);
  MotionSegmenter _segmenter = MotionSegmenter();
  Timer? _hold;
  String _message = 'Esperando una seña';
  String? _detail;
  bool _result = false;
  bool _showHint = true;
  bool _active = true;

  final _participant = TextEditingController();
  bool _consent = false;
  Sign _label = Sign.morning;
  ({Sign label, String participant})? _pending;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _live = LiveCamera(() {
      if (mounted) setState(() {});
    }, _onFrame)..start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_active) {
      _active = true;
      _live.start();
      setState(() {});
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _active = false;
      _live.stop();
      _segmenter = MotionSegmenter();
      _pending = null;
      _hold?.cancel();
      setState(() {
        _result = false;
        _message = 'Esperando una seña';
        _detail = null;
      });
    }
  }

  void _onFrame(int time, Frame? frame) {
    if (!mounted || !_active) return;
    final previous = _segmenter.phase;
    final segment = _segmenter.add(time, frame);
    if (_segmenter.phase == MotionPhase.recording &&
        previous != MotionPhase.recording) {
      _hold?.cancel();
      setState(() {
        _showHint = false;
        _result = false;
        _message = 'Leyendo movimiento…';
        _detail = null;
      });
    }
    if (segment == null) return;
    if (_captureMode && _pending != null) {
      final pending = _pending!;
      setState(() => _pending = null);
      if (segment.isEmpty) {
        _showResult('Repite la captura', false);
      } else {
        unawaited(_save(pending, segment));
      }
      return;
    }
    final sign = _matcher.recognize(segment);
    final scores = sign == null && _matcher.ready && segment.isNotEmpty
        ? _matcher.scores(segment)
        : null;
    assert(() {
      if (scores != null) {
        debugPrint('Señas • DTW: $scores');
      }
      return true;
    }());
    final detail = sign != null || !_matcher.ready
        ? null
        : segment.isEmpty
        ? 'Movimiento muy largo o manos sin seguimiento'
        : scores!.entries
              .map((e) => '${e.key.label} ${e.value.toStringAsFixed(2)}')
              .join(' · ');
    _showResult(
      sign?.label ??
          (_matcher.ready ? 'Sin coincidencia' : 'Faltan ejemplos de LSC'),
      sign != null,
      detail: detail,
    );
    if (sign != null) {
      unawaited(_speak(sign.label));
    }
  }

  Future<void> _speak(String text) async {
    try {
      await cameraActions.invokeMethod<void>('speak', text);
    } catch (error) {
      debugPrint('Señas • voz: $error');
    }
  }

  void _showResult(String message, bool accepted, {String? detail}) {
    _hold?.cancel();
    setState(() {
      _result = accepted;
      _message = message;
      _detail = detail;
    });
    _hold = Timer(Duration(milliseconds: accepted ? 2600 : 1550), () {
      if (!mounted || !_active) return;
      setState(() {
        _result = false;
        _message = 'Esperando una seña';
        _detail = null;
      });
    });
  }

  Future<void> _save(
    ({Sign label, String participant}) pending,
    List<Frame> segment,
  ) async {
    final start = segment.first.time;
    final example = Example(
      pending.label,
      pending.participant,
      DateTime.now().toUtc().microsecondsSinceEpoch.toString(),
      sample(segment).map((f) => f.atTime(f.time - start)).toList(),
    );
    setState(() => _saving = true);
    try {
      final payload = jsonEncode(example);
      await cameraActions.invokeMethod<void>('saveExample', payload);
      _examples.add(readCaptureLines([payload]).single);
      _matcher = Matcher(_examples);
      if (mounted && _active) _showResult('Ejemplo guardado', false);
    } catch (error) {
      debugPrint('Señas • guardar ejemplo: $error');
      if (mounted && _active) _showResult('No se pudo guardar', false);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _captureControls() {
    final pending = _pending != null;
    return Column(
      children: [
        if (!_matcher.ready)
          Text(
            Sign.values
                .map((sign) {
                  final count = _matcher.templates[sign]!.length;
                  return '${sign.label} $count/2';
                })
                .join(' · '),
          ),
        Row(
          children: [
            Expanded(
              child: TextField(
                enabled: !pending,
                controller: _participant,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Código del participante',
                ),
              ),
            ),
            const SizedBox(width: 12),
            DropdownButton<Sign>(
              value: _label,
              items: [
                for (final sign in Sign.values)
                  DropdownMenuItem(value: sign, child: Text(sign.label)),
              ],
              onChanged: pending
                  ? null
                  : (sign) => setState(() => _label = sign!),
            ),
          ],
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text(
            'La persona que conoce LSC autoriza guardar sus puntos para esta demostración.',
          ),
          value: _consent,
          onChanged: pending
              ? null
              : (value) => setState(() => _consent = value!),
        ),
        FilledButton.tonal(
          onPressed: pending
              ? () => setState(() {
                  _pending = null;
                  _segmenter = MotionSegmenter();
                  _message = 'Esperando una seña';
                })
              : _consent &&
                    _participant.text.trim().isNotEmpty &&
                    _live.ready &&
                    !_saving
              ? () {
                  FocusScope.of(context).unfocus();
                  _hold?.cancel();
                  setState(() {
                    _segmenter = MotionSegmenter();
                    _pending = (
                      label: _label,
                      participant: _participant.text.trim(),
                    );
                    _result = false;
                    _message = 'Haz la seña desde el reposo';
                  });
                }
              : null,
          child: Text(pending ? 'Cancelar captura' : 'Capturar un ejemplo'),
        ),
      ],
    );
  }

  Widget _cameraBox() {
    if (_active && _live.error == null && _live.ready) {
      final camera = _live.camera!;
      return Center(
        child: AspectRatio(
          aspectRatio: 1 / camera.value.aspectRatio,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: CameraPreview(
              camera,
              child: RepaintBoundary(
                child: CustomPaint(painter: HandOverlay(_live.hands)),
              ),
            ),
          ),
        ),
      );
    }
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFF243631),
        borderRadius: BorderRadius.circular(22),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_live.error == null)
            const CircularProgressIndicator(color: Color(0xFFC8E7DE)),
          const SizedBox(height: 12),
          Text(
            _live.error ?? 'Abriendo cámara frontal…',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
          if (_live.error != null)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFC8E7DE),
              ),
              onPressed: () async {
                if (_live.permissionDenied) {
                  await cameraActions.invokeMethod<void>('openSettings');
                } else {
                  setState(_live.start);
                }
              },
              child: Text(
                _live.permissionDenied ? 'Abrir ajustes' : 'Reintentar',
              ),
            ),
        ],
      ),
    );
  }

  Widget _resultCard() {
    final text =
        !_captureMode && !_matcher.ready && _message == 'Esperando una seña'
        ? 'Faltan ejemplos de LSC'
        : _message;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 105),
      padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 16),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _result ? _green : const Color(0xFFECE9DD),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Semantics(
        liveRegion: true,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: Column(
            key: ValueKey('$text|${_detail ?? ''}'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: _result ? 38 : 24,
                  fontWeight: _result ? FontWeight.w800 : FontWeight.w600,
                  color: _result ? Colors.white : _ink,
                  height: 1.1,
                ),
              ),
              if (!_result && _detail != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _detail!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: _ink.withValues(alpha: .7),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    resizeToAvoidBottomInset: !_captureMode,
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Señas',
              style: TextStyle(
                fontSize: 29,
                height: 1.1,
                fontWeight: FontWeight.w800,
                color: _ink,
                letterSpacing: -.6,
              ),
            ),
            const Text(
              'Lengua de Señas Colombiana',
              style: TextStyle(
                fontSize: 14,
                color: _green,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (_showHint)
              const Padding(
                padding: EdgeInsets.only(top: 7),
                child: Text(
                  'Encuadra tu rostro, tus manos y la parte superior del torso',
                  style: TextStyle(fontSize: 13, color: _ink),
                ),
              ),
            const SizedBox(height: 10),
            Expanded(child: _cameraBox()),
            const SizedBox(height: 10),
            _resultCard(),
            if (_captureMode) _captureControls(),
          ],
        ),
      ),
    ),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hold?.cancel();
    _participant.dispose();
    _live.dispose();
    super.dispose();
  }
}
