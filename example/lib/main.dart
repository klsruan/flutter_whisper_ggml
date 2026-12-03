import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_whisper_ggml/flutter_whisper.dart';
// Reuse the plugin's platform audio decoder in this repository smoke app.
// ignore: implementation_imports
import 'package:flutter_whisper_ggml/src/platform_runtime.dart' as runtime;

import 'microphone.dart';
import 'selected_file.dart';

void main() => runApp(const WhisperSmokeApp());

class WhisperSmokeApp extends StatelessWidget {
  const WhisperSmokeApp({super.key, this.testDevices});

  final List<WhisperDevice>? testDevices;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'flutter_whisper_ggml smoke test',
    theme: ThemeData(colorSchemeSeed: Colors.indigo),
    home: WhisperSmokePage(testDevices: testDevices),
  );
}

class WhisperSmokePage extends StatefulWidget {
  const WhisperSmokePage({super.key, this.testDevices});

  final List<WhisperDevice>? testDevices;

  @override
  State<WhisperSmokePage> createState() => _WhisperSmokePageState();
}

class _WhisperSmokePageState extends State<WhisperSmokePage> {
  List<WhisperDevice> _devices = const [];
  WhisperDevice? _device;
  SelectedFile? _model;
  SelectedFile? _audio;
  SelectedFile? _vadModel;
  bool _beamSearch = false;
  FlutterWhisper? _session;
  BrowserMicrophone? _microphone;
  bool _recording = false;
  bool _liveMicrophone = true;
  String _microphoneLanguage = 'auto';
  String _preview = '';
  int? _firstMicrophoneTextMs;
  int? _lastMicrophoneWindowDelayMs;
  String _output =
      'Selecione um modelo GGML e um arquivo de áudio para começar.';
  double _progress = 0;
  bool _running = false;
  bool _streaming = false;
  bool _cancelRequested = false;

  @override
  void initState() {
    super.initState();
    try {
      _devices = widget.testDevices ?? FlutterWhisper.availableDevices;
      _device = _devices.firstOrNull;
    } catch (error) {
      _output = 'Não foi possível carregar o runtime: $error';
    }
  }

  Future<void> _selectModel() async {
    final selection = await pickModelFile();
    if (selection == null) return;
    if (!mounted) {
      releaseSelectedFile(selection);
      return;
    }
    if (selection.name.toLowerCase().startsWith('ggml-silero-')) {
      releaseSelectedFile(selection);
      setState(() {
        _output =
            'O Silero VAD detecta fala. Para transcrever, selecione um '
            'modelo Whisper, como ggml-tiny-q5_1.bin.';
      });
      return;
    }
    releaseSelectedFile(_model);
    setState(() => _model = selection);
  }

  Future<void> _selectAudio() async {
    final selection = await pickAudioFile();
    if (selection == null || !mounted) return;
    releaseSelectedFile(_audio);
    setState(() => _audio = selection);
  }

  Future<void> _selectVadModel() async {
    final selection = await pickModelFile();
    if (selection == null) return;
    if (!mounted) {
      releaseSelectedFile(selection);
      return;
    }
    releaseSelectedFile(_vadModel);
    setState(() => _vadModel = selection);
  }

  WhisperVadConfig? get _vadConfig {
    final file = _vadModel;
    return file == null ? null : WhisperVadConfig(modelPath: file.path);
  }

  Future<void> _transcribe({bool microphone = false}) async {
    final model = _model;
    final audio = _audio;
    final device = _device;
    if (model == null ||
        device == null ||
        _running ||
        (!microphone && audio == null)) {
      return;
    }

    setState(() {
      _running = true;
      _cancelRequested = false;
      _progress = 0;
      _preview = '';
      _firstMicrophoneTextMs = null;
      _lastMicrophoneWindowDelayMs = null;
      _output = microphone
          ? 'Aguardando permissão do microfone...'
          : 'Carregando ${model.name}...';
    });

    try {
      if (microphone) {
        final capture = await BrowserMicrophone.start();
        if (!mounted || _cancelRequested) {
          capture.cancel();
          return;
        }
        _microphone = capture;
        setState(() => _output = 'Carregando ${model.name}...');
      }
      final session = await FlutterWhisper.load(
        modelPath: model.path,
        config: WhisperModelConfig.forDevice(device),
        onModelProgress: (value) {
          if (mounted) setState(() => _progress = value / 200);
        },
      );
      if (!mounted) {
        await session.dispose();
        return;
      }
      _session = session;
      if (_cancelRequested) return;
      if (microphone) {
        final capture = _microphone!;
        final captureClock = Stopwatch()..start();
        capture.begin();
        setState(() {
          _recording = true;
          _output = 'Ouvindo o microfone...';
        });
        await _showWindows(
          session.transcribeStream(
            capture.samples,
            window: const Duration(seconds: 2),
            config: WhisperTranscribeConfig(
              language: _microphoneLanguage,
              threads: microphoneThreads,
              vad: _vadConfig,
            ),
            onSegment: _liveMicrophone
                ? (segment) => _showPreview(segment, captureClock)
                : null,
          ),
          showLive: _liveMicrophone,
          captureClock: captureClock,
        );
        return;
      }
      if (_streaming) {
        await _transcribeStream(session, audio!);
        return;
      }
      final liveText = StringBuffer();
      final result = await session.transcribeFile(
        audio!.path,
        config: WhisperTranscribeConfig(
          strategy: _beamSearch
              ? WhisperSamplingStrategy.beamSearch
              : WhisperSamplingStrategy.greedy,
          vad: _vadConfig,
        ),
        onProgress: (value) {
          if (mounted) setState(() => _progress = 0.5 + value / 200);
        },
        onSegment: (segment) {
          liveText.write(segment.text);
          if (mounted) setState(() => _output = liveText.toString().trim());
        },
      );
      if (mounted) {
        setState(() {
          _progress = 1;
          _output = result.text.trim().isEmpty
              ? 'Transcrição concluída sem texto detectado.'
              : result.text.trim();
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _output = _cancelRequested
              ? 'Transcrição cancelada.'
              : 'Erro: $error',
        );
      }
    } finally {
      _microphone?.cancel();
      _microphone = null;
      final session = _session;
      _session = null;
      await session?.dispose();
      if (mounted) {
        setState(() {
          _running = false;
          _recording = false;
          _preview = '';
          if (_cancelRequested) _output = 'Transcrição cancelada.';
        });
      }
    }
  }

  Future<void> _transcribeStream(
    FlutterWhisper session,
    SelectedFile audio,
  ) async {
    setState(() => _output = 'Preparando áudio PCM...');
    final samples = await runtime.createAudioDecoder().decode(audio.path);
    if (!mounted || _cancelRequested) return;
    await _showWindows(
      session.transcribeStream(
        Stream.fromIterable(
          Iterable.generate((samples.length + 3199) ~/ 3200, (index) {
            final start = index * 3200;
            final end = (start + 3200).clamp(start, samples.length);
            return Float32List.sublistView(samples, start, end);
          }),
        ),
        config: WhisperTranscribeConfig(vad: _vadConfig),
      ),
      duration: samples.length / 16000,
    );
  }

  Future<void> _showWindows(
    Stream<WhisperStreamResult> windows, {
    double? duration,
    bool showLive = true,
    Stopwatch? captureClock,
  }) async {
    final output = StringBuffer();
    await for (final window in windows) {
      if (!mounted) return;
      final end = (window.offset + window.duration).inMilliseconds / 1000;
      final start = window.offset.inMilliseconds / 1000;
      final text = window.result.text.trim();
      final elapsedMs = captureClock?.elapsedMilliseconds;
      output.writeln(
        '[${start.toStringAsFixed(2)}–${end.toStringAsFixed(2)} s] '
        '${text.isEmpty ? "(sem texto detectado)" : text}',
      );
      setState(() {
        if (elapsedMs != null) {
          final audioEndMs = (window.offset + window.duration).inMilliseconds;
          _lastMicrophoneWindowDelayMs = (elapsedMs - audioEndMs).clamp(
            0,
            elapsedMs,
          );
          if (text.isNotEmpty) _firstMicrophoneTextMs ??= elapsedMs;
        }
        if (duration != null) {
          _progress = 0.5 + (end / duration).clamp(0.0, 1.0) / 2;
        }
        _preview = '';
        if (showLive) _output = output.toString().trimRight();
      });
    }
    if (mounted) {
      setState(() {
        _progress = 1;
        _preview = '';
        _output = output.isEmpty
            ? 'Nenhuma janela de áudio.'
            : output.toString().trimRight();
      });
    }
  }

  void _showPreview(WhisperSegment segment, Stopwatch captureClock) {
    if (mounted && !_cancelRequested && segment.text.trim().isNotEmpty) {
      setState(() {
        _firstMicrophoneTextMs ??= captureClock.elapsedMilliseconds;
        _preview += segment.text;
      });
    }
  }

  void _cancel() {
    _cancelRequested = true;
    _session?.cancel();
    _microphone?.cancel();
    setState(() => _output = 'Cancelamento solicitado...');
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _microphone?.cancel();
    releaseSelectedFile(_model);
    releaseSelectedFile(_audio);
    releaseSelectedFile(_vadModel);
    _session?.cancel();
    unawaited(_session?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('flutter_whisper_ggml')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text('Escolha um modelo GGML e um arquivo WAV ou MP3.'),
        const SizedBox(height: 20),
        DropdownButtonFormField<WhisperDevice>(
          initialValue: _device,
          decoration: const InputDecoration(
            labelText: 'Dispositivo',
            border: OutlineInputBorder(),
          ),
          items: _devices
              .map(
                (device) => DropdownMenuItem(
                  value: device,
                  child: Text('${device.name} — ${device.description}'),
                ),
              )
              .toList(growable: false),
          onChanged: _running
              ? null
              : (value) => setState(() => _device = value),
        ),
        const SizedBox(height: 12),
        _FileButton(
          label: 'Selecionar modelo GGML',
          fileName: _model?.name,
          onPressed: _running ? null : _selectModel,
        ),
        const SizedBox(height: 12),
        _FileButton(
          label: 'Selecionar áudio (WAV ou MP3)',
          fileName: _audio?.name,
          onPressed: _running ? null : _selectAudio,
        ),
        const SizedBox(height: 20),
        if (microphoneAvailable) ...[
          _FileButton(
            label: 'Selecionar Silero VAD (opcional)',
            fileName: _vadModel?.name,
            onPressed: _running ? null : _selectVadModel,
          ),
          if (_vadModel != null)
            TextButton(
              onPressed: _running
                  ? null
                  : () {
                      releaseSelectedFile(_vadModel);
                      setState(() => _vadModel = null);
                    },
              child: const Text('Desativar VAD'),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Beam search'),
            subtitle: const Text(
              'Modo de arquivo completo. Pode aumentar a latência.',
            ),
            value: _beamSearch,
            onChanged: _running || _streaming
                ? null
                : (value) => setState(() => _beamSearch = value),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Streaming PCM'),
          subtitle: const Text('Transcreve o áudio em janelas de 5 segundos.'),
          value: _streaming,
          onChanged: _running
              ? null
              : (value) => setState(() => _streaming = value),
        ),
        if (microphoneAvailable)
          DropdownButtonFormField<String>(
            initialValue: _microphoneLanguage,
            decoration: const InputDecoration(labelText: 'Idioma do microfone'),
            items: const [
              DropdownMenuItem(
                value: 'auto',
                child: Text('Detectar automaticamente'),
              ),
              DropdownMenuItem(value: 'pt', child: Text('Português')),
              DropdownMenuItem(value: 'en', child: Text('Inglês')),
              DropdownMenuItem(value: 'es', child: Text('Espanhol')),
            ],
            onChanged: _running
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => _microphoneLanguage = value);
                    }
                  },
          ),
        if (microphoneAvailable)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Mostrar microfone ao vivo'),
            subtitle: const Text('Desative para mostrar o texto só ao parar.'),
            value: _liveMicrophone,
            onChanged: _running
                ? null
                : (value) => setState(() => _liveMicrophone = value),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed:
                  !_running &&
                      _model != null &&
                      _audio != null &&
                      _device != null
                  ? _transcribe
                  : null,
              icon: const Icon(Icons.transcribe),
              label: const Text('Transcrever'),
            ),
            if (microphoneAvailable)
              OutlinedButton.icon(
                onPressed: _recording
                    ? () {
                        setState(() => _recording = false);
                        unawaited(_microphone?.stop());
                      }
                    : !_running && _model != null && _device != null
                    ? () => unawaited(_transcribe(microphone: true))
                    : null,
                icon: Icon(_recording ? Icons.stop : Icons.mic),
                label: Text(
                  _recording ? 'Parar microfone' : 'Iniciar microfone',
                ),
              ),
            OutlinedButton(
              onPressed: _running ? _cancel : null,
              child: const Text('Cancelar'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        LinearProgressIndicator(
          value: _running && _microphone != null && _progress >= 0.5
              ? null
              : _progress,
        ),
        const SizedBox(height: 20),
        SelectableText(_output),
        if (_preview.trim().isNotEmpty) SelectableText(_preview.trim()),
        if (_liveMicrophone || !_running) ...[
          if (_firstMicrophoneTextMs case final milliseconds?)
            Text('Primeiro texto desde o início da captura · $milliseconds ms'),
          if (_lastMicrophoneWindowDelayMs case final milliseconds?)
            Text('Atraso após o fim da última janela · $milliseconds ms'),
        ],
      ],
    ),
  );
}

class _FileButton extends StatelessWidget {
  const _FileButton({
    required this.label,
    required this.fileName,
    required this.onPressed,
  });

  final String label;
  final String? fileName;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    icon: const Icon(Icons.folder_open),
    label: Text(fileName == null ? label : '$label: $fileName'),
  );
}
