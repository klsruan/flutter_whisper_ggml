import 'dart:typed_data';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'audio_decoder.dart';
import 'exceptions.dart';
import 'models.dart';
import 'web_whisper_backend.dart';
import 'whisper_backend.dart';
import 'wav_pcm_decoder.dart';

Future<WhisperBackend> loadBackend(
  String modelPath,
  WhisperModelConfig config, {
  void Function(int progress)? onProgress,
}) => WebWhisperBackend.load(modelPath, config, onProgress: onProgress);

WhisperAudioDecoder createAudioDecoder() => WebAudioDecoder();

List<WhisperDevice> get availableDevices => [
  const WhisperDevice(
    index: 0,
    gpuIndex: null,
    name: 'WASM',
    description: 'WebAssembly SIMD/threads',
    type: WhisperDeviceType.cpu,
    freeMemory: 0,
    totalMemory: 0,
  ),
  if (web.window.navigator.getProperty<JSAny?>('gpu'.toJS) != null)
    const WhisperDevice(
      index: 1,
      gpuIndex: 0,
      name: 'WebGPU',
      description: 'Browser GPU with WASM fallback',
      type: WhisperDeviceType.gpu,
      freeMemory: 0,
      totalMemory: 0,
    ),
];

/// Browser WAV and MP3 decoder for HTTP, asset and local `blob:` URLs.
final class WebAudioDecoder implements WhisperAudioDecoder {
  @override
  Future<void> cancel() async {}

  @override
  Future<Float32List> decode(String inputPath) async {
    if (_isWindowsPath(inputPath)) {
      throw const WhisperException(
        'Web browsers cannot read C:\\ paths. Select the audio with the '
        'browser file button or provide an HTTP(S)/asset URL.',
      );
    }
    final uri = Uri.base.resolve(inputPath).toString();
    web.Response response;
    try {
      response = await web.window.fetch(uri.toJS).toDart;
    } catch (error) {
      throw WhisperException(
        'Could not fetch the Web audio file: $uri ($error)',
      );
    }
    if (!response.ok) {
      throw WhisperException(
        'Could not fetch the Web audio file (${response.status}): $uri',
      );
    }
    final contentType =
        response.headers.get('content-type')?.toLowerCase() ?? '';
    final path = Uri.tryParse(uri)?.path.toLowerCase() ?? '';
    final isWav = path.endsWith('.wav') || contentType.contains('wav');
    final isMp3 = path.endsWith('.mp3') || contentType.contains('audio/mpeg');
    if (!isWav && !isMp3 && !uri.startsWith('blob:')) {
      throw const WhisperException(
        'Select a WAV or MP3 file for Web transcription.',
      );
    }
    final buffer = await response.arrayBuffer().toDart;
    final bytes = buffer.toDart.asUint8List();
    final hasWavHeader =
        bytes.length >= 12 &&
        ByteData.sublistView(bytes).getUint32(0) == 0x52494646 &&
        ByteData.sublistView(bytes).getUint32(8) == 0x57415645;
    if (isWav || hasWavHeader) return decodeWavPcm(bytes);

    final web.AudioBuffer audio;
    try {
      final context = web.OfflineAudioContext(1.toJS, 1, 16000);
      audio = await context.decodeAudioData(buffer).toDart;
    } catch (_) {
      throw const WhisperException(
        'The browser could not decode the audio. Select a valid MP3 or WAV file.',
      );
    }
    final channels = audio.numberOfChannels;
    final first = audio.getChannelData(0).toDart;
    if (channels == 1) return first;

    final mono = Float32List(audio.length);
    for (var channel = 0; channel < channels; channel++) {
      final samples = audio.getChannelData(channel).toDart;
      for (var i = 0; i < mono.length; i++) {
        mono[i] += samples[i] / channels;
      }
    }
    return mono;
  }
}

bool _isWindowsPath(String value) =>
    RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(value.trim());
