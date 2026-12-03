# flutter_whisper_ggml

[![CI](https://github.com/klsruan/flutter_whisper_ggml/actions/workflows/ci.yml/badge.svg)](https://github.com/klsruan/flutter_whisper_ggml/actions/workflows/ci.yml)

On-device speech recognition for Flutter on Android, iOS, Linux, macOS, Web,
and Windows. Transcribe WAV, MP3, or a stream of PCM samples using the bundled
whisper.cpp v1.9.5 runtime. [whisper.cpp project](https://github.com/ggml-org/whisper.cpp)

- Receive live segments and export timestamped results as text, JSON, or SRT.
- Download and verify GGML models automatically, or load a model you provide.
- Use Metal, Vulkan, or WebGPU on compatible devices.
- Configure language detection, translation, beam search, and voice activity detection.

> The package is in beta. The public API may change before `1.0.0`.

## Contents

- [Platform support](#platform-support)
- [Quick start](#quick-start)
- [Audio input](#audio-input)
- [Models](#models)
- [Transcription controls](#transcription-controls)
- [Device and GPU selection](#device-and-gpu-selection)
- [Output](#output)
- [WebAssembly](#webassembly)
- [Examples](#examples)
- [Troubleshooting](#troubleshooting)
- [Support](#support)
- [Known limitations](#known-limitations)

## Platform support

| Platform | Packaged runtime |
| --- | --- |
| Android API 24+ · ARM64 and x86_64 | CPU/NEON or Vulkan 1.2 on compatible devices |
| iOS 13+ | CPU with Accelerate or Metal from iOS 16.4 |
| Linux x64 | CPU or Vulkan |
| macOS 10.15+ · ARM64 and x64 | CPU with Accelerate or Metal from macOS 13.3 |
| Web | CPU with WebAssembly SIMD and threads, or WebGPU on compatible browsers |
| Windows x64 | CPU |

Metal is available on compatible GPUs from iOS 16.4 and macOS 13.3. Earlier
supported OS versions use CPU. Available Metal GPUs appear in
`FlutterWhisper.availableDevices`.
Choose a device with `WhisperModelConfig.forDevice(device)`, or set
`useGpu: false` to force CPU. The runtime uses CPU when Metal cannot
initialize.

## Quick start

### 1. Install

```sh
flutter pub add flutter_whisper_ggml
```

The package ships precompiled runtimes. The first transcription requires a
GGML model, which the example below downloads and caches.

### 2. Configure your platform

On **Android**, apps that download models need the following permission as a
direct child of `<manifest>` in `android/app/src/main/AndroidManifest.xml`.

```xml
<uses-permission android:name="android.permission.INTERNET" />
```

On **Web**, configure cross-origin isolation before loading a model. See the
[response headers and local Chrome command](#webassembly).

### 3. Download, load and transcribe

```dart
import 'package:flutter_whisper_ggml/flutter_whisper.dart';

Future<String> transcribeAudio(String audioPathOrUrl) async {
  final whisper = await FlutterWhisper.loadModel(
    model: WhisperModels.tinyQ5_1,
    config: const WhisperModelConfig(useGpu: false),
    onDownloadProgress: (progress) => print('Download ${progress.percent}%'),
  );
  try {
    final result = await whisper.transcribeFile(audioPathOrUrl);
    return result.text;
  } finally {
    await whisper.dispose();
  }
}
```

Pass the path to a WAV or MP3 file on native platforms. On Web, pass an asset
URL, a browser `blob:` URL, or an HTTP(S) URL that allows your app's origin.
The quantized multilingual Tiny model downloads about 31 MiB.

The first `loadModel` call downloads and verifies the model. Later calls can
reuse it from disk on native platforms or from browser Cache Storage on Web.
Once the app and model are available locally, inference runs without a network
connection.

### Load an existing model

```dart
final whisper = await FlutterWhisper.load(
  modelPath: '/path/to/ggml-small-q5_1.bin',
  config: const WhisperModelConfig(
    useGpu: true,
    flashAttention: true,
  ),
  onModelProgress: (progress) => print('model: $progress%'),
);
```

One `FlutterWhisper` instance owns one model context. Calls on the same instance
are serialized. Always call `dispose()` when the session is no longer needed.

## Audio input

WAV and MP3 work on Android, iOS, Linux, macOS, Windows and Web. Native
builds bundle dr_mp3 in the runtime. Web uses the browser's decoder. Both
paths produce mono 16 kHz PCM for inference.
[dr_mp3 source and license](https://github.com/mackron/dr_libs/tree/mp3-0.7.4)
For WAV, the most predictable input is:

- mono;
- 16 kHz;
- signed 16-bit PCM;
- speech normalized without clipping.

The Dart decoder also reads supported PCM/Float WAV variants, mixes multiple
channels to mono and resamples to 16 kHz. Canonical PCM16 remains recommended
because it removes ambiguity before inference.

Convert AAC, M4A, MP4 and other unsupported formats in the application
before calling `transcribeFile`. The full
example demonstrates optional FFmpeg conversion without making FFmpeg a plugin
dependency.

Already decoded mono 16 kHz samples can be passed directly:

```dart
final result = await whisper.transcribe(
  samples,
  config: const WhisperTranscribeConfig(language: 'auto'),
);
```

## Models

Models are not included in the package archive. `WhisperModels.values` contains
all 34 variants supported by the bundled upstream download scripts.

### Recommended models

Choose a multilingual model — one without `.en` — for Brazilian Portuguese.

| Goal | Suggested model | Approximate download |
| --- | --- | ---: |
| Smoke test or very constrained device | `tiny-q5_1` | 31 MiB |
| Lightweight mobile use | `base-q5_1` | 57 MiB |
| Balanced Portuguese/mobile/desktop | `small-q5_1` | 181 MiB |
| Strong desktop quality and speed | `large-v3-turbo-q5_0` | 547 MiB |
| Maximum available quality | `large-v3` | 2.88 GiB |

`.en` models recognize English only. `q5` and `q8` variants are quantized: they
use less storage and memory, with a possible accuracy tradeoff. Large models can
exceed browser, mobile or GPU memory limits even when the download succeeds.

### Automatic cache

```dart
final modelPath = await WhisperModelManager.prepare(
  WhisperModels.largeV3TurboQ5_0,
  directoryPath: optionalModelsDirectory,
  forceDownload: false,
  onProgress: (progress) {
    print('${progress.receivedBytes}/${progress.totalBytes}');
  },
);
```

On native platforms, the default location is a `flutter_whisper_ggml/models`
folder inside the application-support directory. Downloads:

- stream directly to disk instead of buffering the model in memory;
- use a temporary `.part` file;
- verify exact size and SHA-256;
- retain a `.sha256` cache marker after successful verification;
- preserve an existing model if a replacement download fails.

Set `modelDirectory`/`directoryPath` when the native application needs to own
the cache location or delete cached files.

On Web, `loadModel` stores models in Cache Storage for the current browser
origin. The plugin checks size and SHA-256 before storing a model and on each
reuse. A corrupted entry is bypassed and replaced by the next verified
download. `forceDownload: true` refreshes from the network and preserves the
existing verified copy if the refresh fails.

`onDownloadProgress` reports model transfer or cache reuse.
`onModelProgress` reports loading the prepared model into the Worker. On Web,
providing only `onModelProgress` reports both stages on one scale. The
browser can evict cached data. When storage is blocked or full, the current
session can still use the verified download.

To clear all managed models for the current browser origin:

```dart
await WhisperModelManager.clearWebCache(); // Web only
```

Clearing the cache leaves already loaded sessions usable. Direct Web callers
of `WhisperModelManager.prepare` receive a temporary object URL and should call
`WhisperModelManager.releasePreparedModel(url)` after loading it.
`FlutterWhisper.loadModel` manages the URL automatically. For temporary files
or arbitrary URLs supplied to `FlutterWhisper.load`, the browser handles HTTP
caching.

Files named `for-tests-*` in upstream whisper.cpp contain headers but no model
weights. They cannot transcribe audio and are rejected by the native loader.

### Pause, resume and cancel a download

Pass a fresh controller to `FlutterWhisper.loadModel` or
`WhisperModelManager.prepare`, then connect its methods to your controls.

```dart
final controller = WhisperModelDownloadController();
final loading = FlutterWhisper.loadModel(
  model: WhisperModels.tinyEnQ5_1,
  downloadController: controller,
);
// Call controller.pause(), controller.resume() or controller.cancel() from UI events.
try {
  final whisper = await loading;
  // Use the session and dispose it when finished.
} on WhisperModelDownloadCancelled {
  // The user cancelled the transfer.
}
```

Resume continues the current request. After the app closes or the connection
drops, start a new download. Cancellation aborts the active request and
preserves any previously verified cached model.

### All model downloads

Links and exact catalog metadata come from the model repositories used by the
whisper.cpp v1.9.5 download scripts.

| Model | Size | Variant |
| --- | ---: | --- |
| [`tiny`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.bin) | 74 MiB | Multilingual |
| [`tiny-q5_1`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny-q5_1.bin) | 31 MiB | Multilingual, quantized |
| [`tiny-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny-q8_0.bin) | 42 MiB | Multilingual, quantized |
| [`tiny.en`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.en.bin) | 74 MiB | English only |
| [`tiny.en-q5_1`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.en-q5_1.bin) | 31 MiB | English only, quantized |
| [`tiny.en-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.en-q8_0.bin) | 42 MiB | English only, quantized |
| [`base`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin) | 141 MiB | Multilingual |
| [`base-q5_1`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin) | 57 MiB | Multilingual, quantized |
| [`base-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q8_0.bin) | 78 MiB | Multilingual, quantized |
| [`base.en`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin) | 141 MiB | English only |
| [`base.en-q5_1`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en-q5_1.bin) | 57 MiB | English only, quantized |
| [`base.en-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en-q8_0.bin) | 78 MiB | English only, quantized |
| [`small`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin) | 465 MiB | Multilingual |
| [`small-q5_1`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin) | 181 MiB | Multilingual, quantized |
| [`small-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q8_0.bin) | 252 MiB | Multilingual, quantized |
| [`small.en`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin) | 465 MiB | English only |
| [`small.en-q5_1`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en-q5_1.bin) | 181 MiB | English only, quantized |
| [`small.en-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en-q8_0.bin) | 252 MiB | English only, quantized |
| [`small.en-tdrz`](https://huggingface.co/akashmjn/tinydiarize-whisper.cpp/resolve/main/ggml-small.en-tdrz.bin) | 465 MiB | English, experimental speaker turns |
| [`medium`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium.bin) | 1.43 GiB | Multilingual |
| [`medium-q5_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium-q5_0.bin) | 514 MiB | Multilingual, quantized |
| [`medium-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium-q8_0.bin) | 785 MiB | Multilingual, quantized |
| [`medium.en`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium.en.bin) | 1.43 GiB | English only |
| [`medium.en-q5_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium.en-q5_0.bin) | 514 MiB | English only, quantized |
| [`medium.en-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-medium.en-q8_0.bin) | 785 MiB | English only, quantized |
| [`large-v1`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v1.bin) | 2.88 GiB | Multilingual |
| [`large-v2`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v2.bin) | 2.88 GiB | Multilingual |
| [`large-v2-q5_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v2-q5_0.bin) | 1.01 GiB | Multilingual, quantized |
| [`large-v2-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v2-q8_0.bin) | 1.54 GiB | Multilingual, quantized |
| [`large-v3`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3.bin) | 2.88 GiB | Multilingual, highest quality |
| [`large-v3-q5_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-q5_0.bin) | 1.01 GiB | Multilingual, quantized |
| [`large-v3-turbo`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin) | 1.51 GiB | Multilingual, faster large model |
| [`large-v3-turbo-q5_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin) | 547 MiB | Multilingual, recommended desktop balance |
| [`large-v3-turbo-q8_0`](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q8_0.bin) | 834 MiB | Multilingual, higher-precision quantization |

## Transcription controls

`WhisperTranscribeConfig` exposes:

- automatic or explicit language;
- translation to English;
- greedy or beam-search sampling;
- thread count, offset and duration;
- initial prompt and context control;
- token timestamps and segment/token length controls;
- temperature fallback and probability thresholds;
- TinyDiarize and Silero VAD parameters.

Example with beam search and live segments:

```dart
final result = await whisper.transcribeFile(
  wavPath,
  config: const WhisperTranscribeConfig(
    language: 'auto',
    strategy: WhisperSamplingStrategy.beamSearch,
    beamSize: 5,
    tokenTimestamps: true,
    splitOnWord: true,
  ),
  onProgress: (progress) => updateProgress(progress / 100),
  onSegment: appendLiveSegment,
);
```

On native platforms, `onSegment` is called as whisper.cpp decodes segments.
The callback receives a snapshot with its tokens and timestamps. Use the
returned `WhisperResult` for the final transcript.

Cancellation is cooperative:

```dart
whisper.cancel();
```

On native platforms, you can call `cancel()` immediately after starting a
request on an idle session or from a progress or segment callback. A request
cancelled during audio preparation stops before inference. Once inference is
running, it stops at a whisper.cpp cancellation checkpoint. The cancelled
future completes with `WhisperException` (code `-4`), and the session can
transcribe another audio file. Disposing a session waits for its queued work.

Silero VAD requires a separate compatible VAD model path in `WhisperVadConfig`;
the speech-model catalog does not download VAD models automatically.
Use `language: 'auto'` to detect the language and transcribe in a single call.
English-only models always decode as English. You can enable, disable, or
change the VAD model between transcriptions on the same loaded session.
Each call builds its own speech regions and timestamp mapping.

### Continuous PCM input

Use `transcribeStream` with a stream of mono 16 kHz `Float32List` chunks.
Chunks can have different sizes. The plugin groups samples into consecutive
windows and emits one result per decoded window.

```dart
await for (final window in whisper.transcribeStream(
  pcmStream,
  window: const Duration(seconds: 5),
)) {
  print('${window.offset}: ${window.result.text}');
}
```

Segment, token, and VAD timestamps are relative to the start of the stream.
Closing the input flushes the last window. Calling `whisper.cancel()` cancels
the active stream with error code `-4`. Cancelling the output subscription
stops reading audio and requests cancellation of active inference.

The app supplies decoded PCM. Words that straddle window boundaries can be
split or missed because each window is decoded separately. Longer windows
give the decoder more audio at the cost of higher latency.

The browser example can also feed this stream from a live microphone. See
the [example setup](example/README.md#live-microphone) for permissions and
capture controls.

## Device and GPU selection

```dart
final devices = FlutterWhisper.availableDevices;

for (final device in devices) {
  print('${device.name}: ${device.type}');
  print('memory: ${device.freeMemory}/${device.totalMemory}');
}

final selected = devices.first;
final whisper = await FlutterWhisper.load(
  modelPath: modelPath,
  config: WhisperModelConfig.forDevice(selected),
);
```

Use CPU if the model exceeds GPU memory. The Web device list offers WebGPU when the browser exposes the API. The worker checks compatibility when loading the model.

### Windows backend

The pub.dev package bundles the x64 CPU runtime on Windows.

### Linux backend

The pub.dev package includes x64 CPU and Vulkan runtimes. CPU is selected by
default. To bundle the Vulkan runtime in your application:

```bash
FLUTTER_WHISPER_GPU_BACKEND=VULKAN flutter build linux --release
```

The Vulkan runtime requires the Vulkan loader and a compatible driver.

### Android

The packaged ARM64 and x86_64 libraries include both Vulkan and CPU. Vulkan
requires Vulkan 1.2 and a GPU with the features required by GGML.
Select an available GPU through `FlutterWhisper.availableDevices` with
`WhisperModelConfig.forDevice(device)`, or use `useGpu: false` to force CPU.
The app can still run on Android API 24 and later without a compatible GPU.

## Output

`WhisperResult` contains detected language, combined text, timestamped segments,
optional token metadata, optional VAD regions and native timing data.

```dart
final plainText = result.text;
final json = result.toJsonString(pretty: true);
final subtitles = result.toSrt();

final selected = result.format(WhisperOutputFormat.json);
```

JSON uses a stable `schemaVersion: 1` structure. SRT output skips empty cues and
normalizes negative or reversed timestamp ranges.

## WebAssembly

Web inference runs outside the Flutter UI thread in a JavaScript Worker. The
Worker, Emscripten module and WASM binary are package assets loaded automatically
from:

```text
assets/packages/flutter_whisper_ggml/assets/web/
```

Applications do not copy these files into `web/`. A model may be an HTTP(S),
Flutter asset or browser `blob:` URL. Browsers cannot read local paths such as
`C:\models\ggml-small.bin`.

In a browser that exposes WebGPU, choose **WebGPU** in the example or load a
model with `WhisperModelConfig(useGpu: true)`. The worker checks for a GPU
adapter with `shader-f16` and WebAssembly JavaScript Promise Integration
(JSPI). If the check or GPU initialization fails, the worker
loads the CPU WASM variant. Set `useGpu: false` to use CPU directly.

The pthread runtime requires these production response headers:

```text
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

The minimal example includes a Netlify/Cloudflare-compatible `web/_headers`
file. Verify that the chosen host actually applies the headers and that remote
model responses are allowed by its CORS/cross-origin policy.

For local Chrome development, start Flutter with the same headers:

```bash
flutter run -d chrome \
  --web-header=Cross-Origin-Opener-Policy=same-origin \
  --web-header=Cross-Origin-Embedder-Policy=require-corp
```

### Web decoding and cancellation

Web inference uses the CPU. Set `WhisperTranscribeConfig.threads` to request
between one and four threads. The default value `0` keeps a single inference
thread. Compare thread counts on your target devices before choosing a default
for your app.

The Web runtime supports greedy and beam-search decoding, prompts, temperature
fallback, segment limits, token timestamps, and TinyDiarize. Beam search is
available with `strategy: WhisperSamplingStrategy.beamSearch` and can increase
latency. The microphone example uses greedy decoding.
`language: 'auto'` detects the language and then transcribes the audio.
English-only models transcribe as English.
With `tokenTimestamps: true`, both the segment callback and the final result
include token text, probability, and timestamps.

Set `vad: WhisperVadConfig(modelPath: url)` to enable Silero VAD. Supply a
separate Silero model as a same-origin asset, a URL that allows cross-origin
fetches, or a browser file URL. A session loads the VAD model on first use and
reuses it for subsequent windows. The result includes speech regions in
`vadSegments`. VAD can save work when there are pauses, and can filter out
quiet or very short utterances depending on its settings.

Call `whisper.cancel()` while transcription is active to request cancellation
at whisper.cpp's next abort check. The active future completes with a
`WhisperException` whose message is `Transcription cancelled.`. The loaded
model can be reused for a subsequent call. The Dart page and Web Worker
share a cancellation flag, so the request can reach the inference code while
the Worker is busy. The flag and the runtime require cross-origin isolation.

## Examples

### Minimal package example

The local `example/` is an all-platform smoke application. It lets the user
select one GGML `.bin` model and one WAV or MP3 file
without bundling either file.

```bash
cd example
flutter pub get
flutter run -d windows
```

For Chrome, use the [WebAssembly setup](#webassembly) to start the example
with the required headers. The browser opens selected files through temporary
`blob:` URLs.

### Full showcase

The separate
[`flutter_whisper_ggml_example`](https://github.com/klsruan/flutter_whisper_ggml_example)
repository contains the full UI, model dropdown, debugging asset, optional
FFmpeg conversion, progress display, live transcript and integration tests.
Keeping it separate prevents models and FFmpeg binaries from inflating this
package.

## Troubleshooting

| Symptom | Likely cause | Action |
| --- | --- | --- |
| `Failed to fetch` on Web | Local filesystem path, CORS or missing isolation headers | Select files in the browser, use an allowed URL and verify COOP/COEP |
| Web Worker failed to load | Missing or stale Web assets | Rebuild the Flutter app and redeploy the complete Web bundle |
| Only CPU appears | The current runtime or device does not provide GPU acceleration | Check the platform support table and the requirements for your backend |
| `bad magic` | File is not a GGML Whisper model | Select an official `ggml-*.bin` file |
| Model reports headers only | An upstream `for-tests-*` fixture was selected | Download a real model from the catalog |
| SHA-256 verification failed | Incomplete, changed or intercepted download | Retry with `forceDownload: true`; do not use the partial file |
| Android download has no network | `INTERNET` permission is absent | Add the manifest permission shown in Quick start |
| WAV or MP3 rejected | Unsupported/corrupt container or samples | Convert to mono 16 kHz PCM16 WAV |
| Repeated/hallucinated segments | Weak model, music/noise, clipping or unsuitable decoding settings | Improve the WAV, use a stronger multilingual model and tune thresholds/VAD |
| Out of memory or browser tab crash | Model exceeds available RAM/GPU/WASM limits | Use a smaller or quantized model and select CPU if GPU memory is limited |

## Support

For developer support, email [kleriston010@gmail.com](mailto:kleriston010@gmail.com).

## Known limitations

- Microphone capture is application-managed.
- Apple platforms are CI-compiled but await physical-device validation.
- Accuracy, speed and memory depend primarily on model, quantization, audio and
  hardware.

## License

`flutter_whisper_ggml` is distributed under the [MIT License](LICENSE),
copyright (c) 2026 Ruan Dias. The bundled runtime retains the
[whisper.cpp license](LICENSE-whisper.cpp).
Applications must also review the license and usage terms of each model they
distribute or download.
