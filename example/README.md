# Minimal smoke test

This intentionally small application validates `flutter_whisper_ggml` on
Android, iOS, Linux, macOS, Web and Windows. Select a GGML model and a WAV or
MP3 file, then run one transcription. The example contains no model and no
FFmpeg dependency.

## Test PCM streaming in Chrome

Run this from the `example` directory:

```bash
flutter run -d chrome --web-header=Cross-Origin-Opener-Policy=same-origin --web-header=Cross-Origin-Embedder-Policy=require-corp
```

Select a GGML model and a WAV or MP3 file, enable **Streaming PCM**, then click
**Transcrever**. The example decodes the selected file to mono 16 kHz PCM and
feeds it in 200 ms blocks. The transcript displays each decoded five-second
window with its time range, including the final shorter window. **Cancelar**
stops the active stream. Use a file longer than five seconds to see multiple
windows.

### Live microphone

The example reports the time from capture start to the first recognized text
and the delay from the end of the latest audio window to delivery of its
result. The first measurement starts after permission and model loading, and
includes any initial silence. The window delay includes queued audio and
inference. Compare runs with the same audio, model and language.

On the same Chrome page, select a Whisper model and click **Iniciar microfone**.
Allow microphone access when Chrome prompts, then speak. The app processes
two-second windows and shows decoded segments as they arrive. Turn off
**Mostrar microfone ao vivo** to display the transcript only after stopping.
**Parar microfone** sends the remaining audio for transcription. **Cancelar**
stops capture and cancels inference.

Use localhost or HTTPS with the isolation headers from the command above.
If access was previously denied, open the site permissions in Chrome and
allow the microphone. Use a small model to keep up with live audio. With a
multilingual model, select a known language in **Idioma do microfone** to
skip automatic detection on each window. The example requests up to four
inference threads, depending on what the browser reports.

Select `ggml-silero-v6.2.0.bin` in **Selecionar Silero VAD (opcional)** to
detect speech before transcription. **Desativar VAD** restores the default.
To compare latency, read the same sentence with pauses in each mode. The
Chrome integration test logs time to first text and completion for a WAV with
silence added. **Beam search** is available for full-file transcription.

The full-featured example lives in the separate
[`flutter_whisper_ggml_example`](https://github.com/klsruan/flutter_whisper_ggml_example)
repository.
