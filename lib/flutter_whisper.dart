/// On-device speech recognition for Flutter using whisper.cpp.
///
/// Use [FlutterWhisper.loadModel] to download and cache a catalog model,
/// or [FlutterWhisper.load] to open a model you already have.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'src/models.dart';
import 'src/audio_decoder.dart';
import 'src/exceptions.dart';
import 'src/model_catalog.dart';
import 'src/model_manager.dart';
import 'src/platform_runtime.dart' as runtime;
import 'src/whisper_backend.dart';

export 'src/exceptions.dart';
export 'src/models.dart';
export 'src/model_catalog.dart';
export 'src/model_manager.dart';
export 'src/result_formatters.dart';
export 'src/audio_decoder.dart' show WhisperAudioDecoder;
export 'src/whisper_backend.dart' show WhisperBackend;

/// A reusable, offline whisper.cpp transcription session.
class FlutterWhisper {
  FlutterWhisper._(this._native, this._audioDecoder);

  /// Creates a session backed by a test double.
  ///
  /// Applications should use [load].
  FlutterWhisper.withBackend(
    WhisperBackend backend, {
    WhisperAudioDecoder? audioDecoder,
  }) : _native = backend,
       _audioDecoder = audioDecoder ?? runtime.createAudioDecoder();

  final WhisperBackend _native;
  final WhisperAudioDecoder _audioDecoder;
  bool _disposed = false;
  bool _cancelRequested = false;
  Future<void>? _queue;
  void Function()? _stopStream;

  /// Loads a GGML Whisper model from [modelPath].
  static Future<FlutterWhisper> load({
    required String modelPath,
    WhisperModelConfig config = const WhisperModelConfig(),
    void Function(int progress)? onModelProgress,
  }) async {
    return FlutterWhisper._(
      await runtime.loadBackend(modelPath, config, onProgress: onModelProgress),
      runtime.createAudioDecoder(),
    );
  }

  /// Downloads (or reuses) [model] and loads it into whisper.cpp.
  ///
  /// Native platforms cache models in the application support directory. Set
  /// [modelDirectory] to control that location. Web stores models in the
  /// browser cache after verification. [onDownloadProgress] reports download
  /// or cache reuse, and [onModelProgress] reports loading the prepared model.
  static Future<FlutterWhisper> loadModel({
    required WhisperModel model,
    String? modelDirectory,
    bool forceDownload = false,
    WhisperModelConfig config = const WhisperModelConfig(),
    WhisperModelDownloadCallback? onDownloadProgress,
    WhisperModelDownloadController? downloadController,
    void Function(int progress)? onModelProgress,
  }) async {
    final combinedWebProgress = kIsWeb && onDownloadProgress == null
        ? onModelProgress
        : null;
    final modelPath = await WhisperModelManager.prepare(
      model,
      directoryPath: modelDirectory,
      forceDownload: forceDownload,
      downloadController: downloadController,
      onProgress: combinedWebProgress == null
          ? onDownloadProgress
          : (progress) => combinedWebProgress(progress.percent ~/ 2),
    );
    try {
      return await load(
        modelPath: modelPath,
        config: config,
        onModelProgress: combinedWebProgress == null
            ? onModelProgress
            : (progress) => combinedWebProgress(50 + progress ~/ 2),
      );
    } finally {
      WhisperModelManager.releasePreparedModel(modelPath);
    }
  }

  /// Lists the devices compiled into and detected by the native GGML runtime.
  static List<WhisperDevice> get availableDevices => runtime.availableDevices;

  /// Decodes and transcribes a WAV or MP3 file.
  ///
  /// For consistent input across platforms, use mono 16 kHz PCM16 WAV.
  Future<WhisperResult> transcribeFile(
    String inputPath, {
    WhisperTranscribeConfig config = const WhisperTranscribeConfig(),
    void Function(int progress)? onProgress,
    void Function(WhisperSegment segment)? onSegment,
  }) => _enqueue(() async {
    final samples = await _audioDecoder.decode(inputPath);
    if (_cancelRequested) {
      throw const WhisperException('Transcription cancelled.', code: -4);
    }
    _ensureActive();
    return _native.transcribe(
      samples,
      config,
      onProgress: onProgress,
      onSegment: onSegment,
    );
  });

  /// Transcribes mono 16 kHz PCM samples normalized to `[-1.0, 1.0]`.
  Future<WhisperResult> transcribe(
    Float32List samples, {
    WhisperTranscribeConfig config = const WhisperTranscribeConfig(),
    void Function(int progress)? onProgress,
    void Function(WhisperSegment segment)? onSegment,
  }) => _enqueue(
    () => _native.transcribe(
      samples,
      config,
      onProgress: onProgress,
      onSegment: onSegment,
    ),
  );

  /// Transcribes a stream of mono 16 kHz PCM in consecutive windows.
  ///
  /// Closing the input flushes the last window. Cancelling the subscription
  /// stops the input and any active inference. Offset and duration options
  /// apply to individual files and cannot be used here.
  /// [onSegment] previews decoded segments before their window is finalized.
  Stream<WhisperStreamResult> transcribeStream(
    Stream<Float32List> audio, {
    Duration window = const Duration(seconds: 5),
    WhisperTranscribeConfig config = const WhisperTranscribeConfig(),
    void Function(WhisperSegment segment)? onSegment,
  }) {
    if (window < const Duration(milliseconds: 100) ||
        window > const Duration(seconds: 30)) {
      throw ArgumentError.value(window, 'window', 'Use 100 ms to 30 seconds.');
    }
    if (config.offset != Duration.zero || config.duration != null) {
      throw ArgumentError(
        'Stream transcription does not accept offset or duration.',
      );
    }
    final capacity = window.inMicroseconds * 16000 ~/ 1000000;
    StreamIterator<Float32List>? input;
    var stopped = false;
    var subscriberCancelled = false;
    Completer<void>? paused;
    late final StreamController<WhisperStreamResult> output;
    void stop() {
      stopped = true;
      paused?.complete();
      paused = null;
      final active = input;
      if (active != null) unawaited(active.cancel().catchError((Object _) {}));
      _native.cancel();
    }

    Future<void> run() async {
      try {
        await _enqueue<void>(() async {
          if (stopped) return;
          final iterator = StreamIterator(audio);
          input = iterator;
          _stopStream = stop;
          final buffer = Float32List(capacity);
          var length = 0;
          var consumed = 0;
          Future<void> decodeWindow() async {
            final offset = _sampleTime(consumed);
            final result = await _native.transcribe(
              Float32List.sublistView(buffer, 0, length),
              config,
              onSegment: onSegment == null
                  ? null
                  : (segment) {
                      if (!stopped) onSegment(_shiftSegment(segment, offset));
                    },
            );
            if (!stopped) {
              output.add(
                WhisperStreamResult(
                  offset: offset,
                  duration: _sampleTime(length),
                  result: _shiftResult(result, offset),
                ),
              );
            }
            consumed += length;
            length = 0;
          }

          try {
            while (!stopped && await iterator.moveNext()) {
              final chunk = iterator.current;
              var start = 0;
              while (!stopped && start < chunk.length) {
                await paused?.future;
                if (stopped) break;
                final end = (start + capacity - length).clamp(
                  start,
                  chunk.length,
                );
                buffer.setRange(length, length + end - start, chunk, start);
                length += end - start;
                start = end;
                if (length == capacity) await decodeWindow();
              }
            }
            await paused?.future;
            if (!stopped && length > 0) await decodeWindow();
          } finally {
            _stopStream = null;
            input = null;
            await iterator.cancel();
          }
        });
      } catch (error, stack) {
        if (!stopped) output.addError(error, stack);
      } finally {
        if (stopped && !subscriberCancelled && !_disposed) {
          output.addError(
            const WhisperException('Transcription cancelled.', code: -4),
          );
        }
        unawaited(output.close());
      }
    }

    output = StreamController(
      onListen: () => unawaited(run()),
      onPause: () => paused = Completer<void>(),
      onResume: () {
        paused?.complete();
        paused = null;
      },
      onCancel: () {
        subscriberCancelled = true;
        if (input != null) stop();
        stopped = true;
      },
    );
    return output.stream;
  }

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    _ensureActive();
    final previous = _queue;
    final result = Completer<T>();
    final done = result.future.then<void>((_) {}, onError: (_) {});
    _queue = done;

    void run() {
      result.complete(
        Future<T>.sync(() {
          _ensureActive();
          _cancelRequested = false;
          return operation();
        }).whenComplete(() {
          if (identical(_queue, done)) _queue = null;
        }),
      );
    }

    // An idle session starts immediately so cancel() can reach that request.
    if (previous == null) {
      run();
    } else {
      unawaited(previous.then((_) => run()));
    }
    return result.future;
  }

  /// Requests cancellation of the active transcription.
  void cancel() {
    _ensureActive();
    _cancelRequested = true;
    unawaited(_audioDecoder.cancel());
    final stopStream = _stopStream;
    if (stopStream != null) {
      stopStream();
    } else {
      _native.cancel();
    }
  }

  /// Releases the native context after queued work completes.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _stopStream?.call();
    await _queue;
    _native.dispose();
  }

  void _ensureActive() {
    if (_disposed) {
      throw StateError('FlutterWhisper has already been disposed.');
    }
  }
}

Duration _sampleTime(int samples) =>
    Duration(microseconds: samples * 1000000 ~/ 16000);

WhisperResult _shiftResult(WhisperResult result, Duration offset) =>
    WhisperResult(
      language: result.language,
      timings: result.timings,
      segments: [
        for (final segment in result.segments) _shiftSegment(segment, offset),
      ],
      vadSegments: [
        for (final segment in result.vadSegments)
          WhisperVadSegment(
            start: segment.start + offset,
            end: segment.end + offset,
          ),
      ],
    );

WhisperSegment _shiftSegment(WhisperSegment segment, Duration offset) =>
    WhisperSegment(
      text: segment.text,
      start: segment.start + offset,
      end: segment.end + offset,
      speakerTurnNext: segment.speakerTurnNext,
      noSpeechProbability: segment.noSpeechProbability,
      tokens: [
        for (final token in segment.tokens)
          WhisperToken(
            id: token.id,
            text: token.text,
            probability: token.probability,
            start: token.start + offset,
            end: token.end + offset,
          ),
      ],
    );
