import 'dart:typed_data';

const microphoneAvailable = false;
int get microphoneThreads => 1;

class BrowserMicrophone {
  static Future<BrowserMicrophone> start() async =>
      throw UnsupportedError('Microfone dispon?vel apenas no navegador.');

  Stream<Float32List> get samples => const Stream.empty();
  void begin() {}
  Future<void> stop() async {}
  void cancel() {}
}
