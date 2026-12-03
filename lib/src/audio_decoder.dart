import 'dart:math' as math;
import 'dart:typed_data';

/// Converts audio input into the PCM format required by whisper.cpp.
abstract interface class WhisperAudioDecoder {
  /// Reads [inputPath] and returns normalized mono PCM samples at 16 kHz.
  Future<Float32List> decode(String inputPath);

  /// Requests cancellation of the current audio preparation.
  Future<void> cancel();
}

Float32List resampleMonoPcm(
  Float32List mono,
  int sampleRate,
  int targetSampleRate,
) {
  if (sampleRate == targetSampleRate || mono.isEmpty) return mono;
  final outputLength = math.max(
    1,
    (mono.length * targetSampleRate / sampleRate).round(),
  );
  final output = Float32List(outputLength);
  final scale = sampleRate / targetSampleRate;
  for (var index = 0; index < outputLength; index++) {
    final source = index * scale;
    final left = source.floor().clamp(0, mono.length - 1);
    final right = math.min(left + 1, mono.length - 1);
    final fraction = source - left;
    output[index] = mono[left] + (mono[right] - mono[left]) * fraction;
  }
  return output;
}
