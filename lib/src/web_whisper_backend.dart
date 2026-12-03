import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'exceptions.dart';
import 'models.dart';
import 'whisper_backend.dart';

@JS('SharedArrayBuffer')
extension type _CancelBuffer._(JSObject _) implements JSObject {
  external _CancelBuffer(int byteLength);
}

@JS('Int32Array')
extension type _CancelView._(JSObject _) implements JSObject {
  external _CancelView(_CancelBuffer buffer);
}

@JS('Atomics.store')
external int _storeCancel(_CancelView view, int index, int value);

final class WebWhisperBackend implements WhisperBackend {
  WebWhisperBackend._(this._worker) {
    _worker.addEventListener('message', _onMessage.toJS);
    _worker.addEventListener('error', _onError.toJS);
  }

  static const _assetBase = 'assets/packages/flutter_whisper_ggml/assets/web';
  static const workerUrl = '$_assetBase/flutter_whisper_worker.js';
  static const moduleUrl = '$_assetBase/flutter_whisper.js';
  static const webGpuModuleUrl = '$_assetBase/flutter_whisper_webgpu.js';

  static Future<WebWhisperBackend> load(
    String modelUrl,
    WhisperModelConfig config, {
    void Function(int progress)? onProgress,
  }) async {
    if (RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(modelUrl.trim())) {
      throw const WhisperException(
        'Web browsers cannot read C:\\ model paths. Select the model with '
        'the browser file button or provide an HTTP(S)/asset URL.',
      );
    }
    if (!web.window.crossOriginIsolated) {
      throw const WhisperException(
        'Whisper Web requires cross-origin isolation. Configure COOP and COEP.',
      );
    }
    final backend = WebWhisperBackend._(web.Worker(workerUrl.toJS));
    try {
      final response = await backend._request('init', {
        'modelUrl': Uri.base.resolve(modelUrl).toString(),
        'moduleUrl': Uri.base.resolve(moduleUrl).toString(),
        'webGpuModuleUrl': Uri.base.resolve(webGpuModuleUrl).toString(),
        'useGpu': config.useGpu,
        'gpuDevice': config.gpuDevice,
        'flashAttention': config.flashAttention,
      }, onProgress: onProgress);
      backend._usingWebGpu = response['usingWebGpu'] == true;
      return backend;
    } catch (_) {
      backend.dispose();
      rethrow;
    }
  }

  final web.Worker _worker;
  final Map<int, Completer<Map<String, Object?>>> _pending = {};
  final Map<int, void Function(int)> _progress = {};
  final Map<int, void Function(WhisperSegment)> _segments = {};
  _CancelView? _activeCancel;
  var _nextRequest = 0;
  var _disposed = false;
  var _usingWebGpu = false;

  bool get usingWebGpu => _usingWebGpu;

  @override
  Future<WhisperResult> transcribe(
    Float32List samples,
    WhisperTranscribeConfig config, {
    void Function(int progress)? onProgress,
    void Function(WhisperSegment segment)? onSegment,
  }) async {
    if (_disposed) throw StateError('Web Whisper backend is disposed.');
    if (samples.isEmpty) {
      throw const WhisperException('Audio samples cannot be empty.');
    }
    if (_activeCancel != null) {
      throw StateError('A Web transcription is already in progress.');
    }
    final cancelBuffer = _CancelBuffer(4);
    _activeCancel = _CancelView(cancelBuffer);
    try {
      final response = await _request(
        'transcribe',
        {
          'samples': samples,
          'config': {
            'language': config.language,
            'translate': config.translate,
            'threads': config.threads,
            'tokenTimestamps': config.tokenTimestamps,
            'noContext': config.noContext,
            'singleSegment': config.singleSegment,
            'initialPrompt': config.initialPrompt,
            'temperature': config.temperature,
            'beamSearch': config.strategy == WhisperSamplingStrategy.beamSearch,
            'beamSize': config.beamSize,
            'beamPatience': config.beamPatience,
            'bestOf': config.bestOf,
            'offsetMs': config.offset.inMilliseconds,
            'durationMs': config.duration?.inMilliseconds ?? 0,
            'maxSegmentLength': config.maxSegmentLength,
            'splitOnWord': config.splitOnWord,
            'maxTokens': config.maxTokensPerSegment,
            'audioContext': config.audioContext,
            'tinyDiarize': config.tinyDiarize,
            'suppressRegex': config.suppressRegex,
            'temperatureIncrement': config.temperatureIncrement,
            'entropyThreshold': config.entropyThreshold,
            'logProbabilityThreshold': config.logProbabilityThreshold,
            'noSpeechThreshold': config.noSpeechThreshold,
            if (config.vad case final vad?)
              'vad': {
                'url': Uri.base.resolve(vad.modelPath).toString(),
                'threshold': vad.threshold,
                'minSpeechMs': vad.minimumSpeechDuration.inMilliseconds,
                'minSilenceMs': vad.minimumSilenceDuration.inMilliseconds,
                'maxSpeechSeconds':
                    vad.maximumSpeechDuration.inMilliseconds / 1000,
                'paddingMs': vad.speechPadding.inMilliseconds,
                'samplesOverlap': vad.samplesOverlap,
              },
          },
        },
        onProgress: onProgress,
        onSegment: onSegment,
        cancelBuffer: cancelBuffer,
      );
      final encoded = response['result'];
      final map = encoded is String
          ? jsonDecode(encoded) as Map<String, Object?>
          : (encoded as Map).cast<String, Object?>();
      return _resultFromJson(map);
    } finally {
      _activeCancel = null;
    }
  }

  Future<Map<String, Object?>> _request(
    String command,
    Map<String, Object?> payload, {
    void Function(int)? onProgress,
    void Function(WhisperSegment)? onSegment,
    _CancelBuffer? cancelBuffer,
  }) {
    final id = _nextRequest++;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    if (onProgress != null) _progress[id] = onProgress;
    if (onSegment != null) _segments[id] = onSegment;
    final message =
        {'id': id, 'command': command, ...payload}.jsify()! as JSObject;
    if (cancelBuffer != null) message['cancelBuffer'] = cancelBuffer;
    try {
      _worker.postMessage(message);
    } catch (error, stackTrace) {
      _pending.remove(id);
      _progress.remove(id);
      _segments.remove(id);
      completer.completeError(error, stackTrace);
    }
    return completer.future;
  }

  void _onMessage(web.Event event) {
    final value = (event as web.MessageEvent).data.dartify();
    if (value is! Map) return;
    final message = value.cast<String, Object?>();
    final id = (message['id'] as num?)?.toInt();
    if (id == null) return;
    if (message['event'] == 'progress') {
      _progress[id]?.call((message['progress'] as num).toInt());
      return;
    }
    if (message['event'] == 'segment') {
      final raw = message['segment'];
      if (raw is Map) {
        _segments[id]?.call(_segmentFromJson(raw.cast<String, Object?>()));
      }
      return;
    }
    _progress.remove(id);
    _segments.remove(id);
    final completer = _pending.remove(id);
    if (completer == null) return;
    if (message['ok'] == true) {
      completer.complete(message);
    } else {
      completer.completeError(
        WhisperException(
          message['error']?.toString() ?? 'Unknown WebAssembly worker error.',
        ),
      );
    }
  }

  void _onError(web.Event event) {
    final error = WhisperException(
      'The whisper.cpp Web Worker failed to load. Build and copy the '
      'Emscripten artifacts into assets/web.',
    );
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
    _progress.clear();
    _segments.clear();
  }

  @override
  void cancel() {
    final active = _activeCancel;
    if (!_disposed && active != null) _storeCancel(active, 0, 1);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _worker.terminate();
    final error = StateError('Web Whisper backend was disposed.');
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
    _progress.clear();
    _segments.clear();
  }
}

WhisperResult _resultFromJson(Map<String, Object?> value) {
  final segments = (value['segments'] as List? ?? const [])
      .cast<Map>()
      .map((segment) {
        final data = segment.cast<String, Object?>();
        return _segmentFromJson(data);
      })
      .toList(growable: false);
  return WhisperResult(
    language: value['language']?.toString() ?? '',
    segments: segments,
    vadSegments: [
      for (final region
          in (value['vadSegments'] as List? ?? const []).cast<Map>())
        WhisperVadSegment(
          start: _centiseconds(region['start']),
          end: _centiseconds(region['end']),
        ),
    ],
  );
}

WhisperSegment _segmentFromJson(Map<String, Object?> data) => WhisperSegment(
  text: data['text']?.toString() ?? '',
  start: _centiseconds(data['start']),
  end: _centiseconds(data['end']),
  speakerTurnNext: data['speakerTurnNext'] == true,
  noSpeechProbability: (data['noSpeechProbability'] as num?)?.toDouble() ?? 0,
  tokens: (data['tokens'] as List? ?? const [])
      .map((raw) {
        final token = raw as Map;
        return WhisperToken(
          id: (token['id'] as num).toInt(),
          text: token['text'] as String,
          probability: (token['probability'] as num).toDouble(),
          start: _centiseconds(token['start']),
          end: _centiseconds(token['end']),
        );
      })
      .toList(growable: false),
);

Duration _centiseconds(Object? value) =>
    Duration(milliseconds: ((value as num?)?.toInt() ?? 0) * 10);
