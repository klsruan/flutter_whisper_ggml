import 'dart:typed_data';

import 'models.dart';

/// Internal backend contract, public only to support deterministic package tests.
abstract interface class WhisperBackend {
  /// Transcribes mono PCM at 16 kHz and reports progress and segments.
  Future<WhisperResult> transcribe(
    Float32List samples,
    WhisperTranscribeConfig config, {
    void Function(int progress)? onProgress,
    void Function(WhisperSegment segment)? onSegment,
  });

  /// Requests cancellation of the active transcription.
  void cancel();

  /// Releases the resources owned by this backend.
  void dispose();
}
