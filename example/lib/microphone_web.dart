import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

const microphoneAvailable = true;
int get microphoneThreads =>
    web.window.navigator.hardwareConcurrency.clamp(1, 4);

class BrowserMicrophone {
  BrowserMicrophone._(this._context, this._media, this._node) {
    _node.port.onmessage = _onMessage.toJS;
    _node.onprocessorerror = ((web.Event _) {
      _finish(StateError('O processamento do microfone falhou.'));
    }).toJS;
  }

  final web.AudioContext _context;
  final web.MediaStream _media;
  final web.AudioWorkletNode _node;
  final _audio = StreamController<Float32List>();
  final _finished = Completer<void>();
  var _pending = 0;
  var _stopping = false;

  static Future<BrowserMicrophone> start() async {
    if (!web.window.isSecureContext) {
      throw StateError('Abra o exemplo em HTTPS ou localhost.');
    }
    final context = web.AudioContext(
      web.AudioContextOptions(sampleRate: 16000),
    );
    web.MediaStream? media;
    try {
      final resumed = context.resume().toDart;
      // Register an error handler immediately while permission is pending.
      unawaited(resumed.then<void>((_) {}, onError: (Object _) {}));
      media = await web.window.navigator.mediaDevices
          .getUserMedia(web.MediaStreamConstraints(audio: true.toJS))
          .toDart;
      await resumed;
      await context.audioWorklet.addModule('microphone_worklet.js').toDart;
      if (context.sampleRate != 16000) {
        throw StateError('O navegador n?o abriu o ?udio a 16 kHz.');
      }
      final node = web.AudioWorkletNode(context, 'whisper-microphone');
      return BrowserMicrophone._(context, media, node);
    } catch (_) {
      for (final track
          in media?.getTracks().toDart ?? <web.MediaStreamTrack>[]) {
        track.stop();
      }
      await context.close().toDart;
      rethrow;
    }
  }

  Stream<Float32List> get samples => _audio.stream.map((chunk) {
    _pending -= chunk.length;
    return chunk;
  });

  void begin() {
    _context.createMediaStreamSource(_media).connect(_node);
    _node.connect(_context.destination);
  }

  void _onMessage(web.MessageEvent event) {
    if (_finished.isCompleted) return;
    final data = event.data;
    if (data == null) {
      _finish();
      return;
    }
    final samples = (data as JSFloat32Array).toDart;
    _pending += samples.length;
    if (_pending > 30 * 16000) {
      _finish(StateError('A transcri??o ficou mais de 30 s atr?s da captura.'));
      return;
    }
    _audio.add(samples);
  }

  Future<void> stop() async {
    if (!_stopping && !_finished.isCompleted) {
      _stopping = true;
      _node.port.postMessage('stop'.toJS);
    }
    await _finished.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        _finish(StateError('O navegador n?o confirmou a parada do microfone.'));
      },
    );
  }

  void cancel() => _finish();

  void _finish([Object? error]) {
    if (_finished.isCompleted) return;
    _finished.complete();
    _node.port.onmessage = null;
    _node.port.close();
    _node.disconnect();
    for (final track in _media.getTracks().toDart) {
      track.stop();
    }
    unawaited(
      _context.close().toDart.then<void>((_) {}, onError: (Object _) {}),
    );
    if (error != null) _audio.addError(error);
    unawaited(_audio.close());
  }
}
