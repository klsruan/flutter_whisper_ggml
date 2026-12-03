import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'audio_decoder.dart';
import 'exceptions.dart';
import 'native_library.dart';
import 'wav_pcm_decoder.dart';

final class NativeAudioDecoder implements WhisperAudioDecoder {
  @override
  Future<Float32List> decode(String inputPath) async {
    final path = inputPath.trim();
    final lowerPath = path.toLowerCase();
    final isMp3 = lowerPath.endsWith('.mp3');
    if (!isMp3 && !lowerPath.endsWith('.wav')) {
      throw const WhisperException(
        'Select a WAV or MP3 file for transcription.',
      );
    }
    final input = File(path);
    if (!await input.exists()) {
      throw WhisperException('Audio file does not exist: $path');
    }
    if (isMp3) {
      return Isolate.run(() => _decodeMp3(File(path).readAsBytesSync()));
    }
    final bytes = await input.readAsBytes();
    return decodeWavPcm(bytes);
  }

  @override
  Future<void> cancel() async {}
}

typedef _DecodeMp3Native =
    Pointer<Float> Function(
      Pointer<Uint8>,
      Size,
      Pointer<Uint64>,
      Pointer<Uint32>,
    );
typedef _DecodeMp3Dart =
    Pointer<Float> Function(
      Pointer<Uint8>,
      int,
      Pointer<Uint64>,
      Pointer<Uint32>,
    );

Float32List _decodeMp3(Uint8List bytes) {
  const invalidMp3 = WhisperException('The MP3 file has no decodable audio.');
  if (bytes.isEmpty) throw invalidMp3;
  final library = openWhisperNativeLibrary();
  final decode = library.lookupFunction<_DecodeMp3Native, _DecodeMp3Dart>(
    'fw_decode_mp3',
  );
  final free = library
      .lookupFunction<
        Void Function(Pointer<Float>),
        void Function(Pointer<Float>)
      >('fw_free_mp3');
  return using((arena) {
    final input = arena<Uint8>(bytes.length);
    input.asTypedList(bytes.length).setAll(0, bytes);
    final frames = arena<Uint64>();
    final rate = arena<Uint32>();
    final pcm = decode(input, bytes.length, frames, rate);
    if (pcm == nullptr) throw invalidMp3;
    try {
      final mono = pcm.asTypedList(frames.value);
      return rate.value == 16000
          ? Float32List.fromList(mono)
          : resampleMonoPcm(mono, rate.value, 16000);
    } finally {
      free(pcm);
    }
  });
}
