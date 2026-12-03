import 'dart:ffi';
import 'dart:io';

DynamicLibrary openWhisperNativeLibrary() {
  if (Platform.isIOS || Platform.isMacOS) return DynamicLibrary.process();
  final libraryName = switch (Platform.operatingSystem) {
    'windows' => 'flutter_whisper_plugin.dll',
    'linux' || 'android' => 'libflutter_whisper_plugin.so',
    _ => throw UnsupportedError(
      'flutter_whisper native is unsupported on ${Platform.operatingSystem}.',
    ),
  };
  return DynamicLibrary.open(libraryName);
}
