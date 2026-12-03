'use strict';

let moduleInstance = null;
let context = 0;
let usingWebGpu = false;
let loadedVadUrl = null;
const vadPath = '/whisper-vad.bin';

function reply(id, body) {
  self.postMessage({ id, ...body });
}

async function downloadModel(id, url) {
  const response = await fetch(url);
  if (!response.ok) {
    throw new Error(`Model download failed (${response.status}): ${url}`);
  }
  const total = Number(response.headers.get('content-length') || 0);
  if (!response.body || !total) {
    const bytes = new Uint8Array(await response.arrayBuffer());
    reply(id, { event: 'progress', progress: 100 });
    return bytes;
  }
  const reader = response.body.getReader();
  const chunks = [];
  let received = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
    received += value.length;
    reply(id, {
      event: 'progress',
      progress: Math.min(100, Math.round((received * 100) / total)),
    });
  }
  const bytes = new Uint8Array(received);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  return bytes;
}

async function loadModule(url, useGpu) {
  self.importScripts(url);
  const factory = useGpu ? self.createFlutterWhisperWebGpuModule : self.createFlutterWhisperModule;
  if (typeof factory !== 'function') {
    throw new Error('The Emscripten module factory was not found.');
  }
  const moduleBase = new URL('.', url).href;
  return factory({
    mainScriptUrlOrBlob: url,
    locateFile: (file) => new URL(file, moduleBase).href,
    print: (text) => console.log(`[whisper.cpp] ${text}`),
    printErr: (text) => console.error(`[whisper.cpp] ${text}`),
  });
}

async function createContext(message, model, url, useGpu) {
  moduleInstance = await loadModule(url, useGpu);
  const modelPath = '/whisper-model.bin';
  moduleInstance.FS.writeFile(modelPath, model);
  try {
    context = await moduleInstance.ccall('fw_web_create', 'number',
      ['string', 'number', 'number', 'number'],
      [modelPath, Number(useGpu), Number(Boolean(message.flashAttention)), message.gpuDevice || 0],
      useGpu ? { async: true } : undefined);
  } finally {
    moduleInstance.FS.unlink(modelPath);
  }
  if (!context) throw new Error('whisper.cpp could not load the Web model.');
}

async function initialize(message) {
  const model = await downloadModel(message.id, message.modelUrl);
  if (model.byteLength < 1024 * 1024) {
    throw new Error(
      'The selected model is incomplete. for-tests-* files contain headers only.',
    );
  }
  const magic = new DataView(
    model.buffer,
    model.byteOffset,
    model.byteLength,
  ).getUint32(0, true);
  if (magic !== 0x67676d6c) {
    throw new Error('The selected file is not a valid GGML Whisper model.');
  }
  if (message.useGpu && message.webGpuModuleUrl && navigator.gpu &&
      typeof WebAssembly.promising === 'function' &&
      typeof WebAssembly.Suspending === 'function') {
    try {
      const adapter = await navigator.gpu.requestAdapter();
      if (adapter?.features.has('shader-f16')) {
        await createContext(message, model, message.webGpuModuleUrl, true);
        usingWebGpu = Boolean(moduleInstance._fw_web_uses_gpu(context));
        if (usingWebGpu) return;
        await moduleInstance.ccall('fw_web_destroy', null, ['number'], [context], { async: true });
      }
    } catch (error) {
      console.warn('[whisper.cpp] WebGPU initialization failed:', error);
    }
  }
  await createContext(message, model, message.moduleUrl, false);
}

async function transcribe(message) {
  if (!moduleInstance || !context) throw new Error('WASM model is not loaded.');
  const config = message.config || {};
  const vad = config.vad;
  const cancelView = new Int32Array(message.cancelBuffer);
  const reloadVad = Boolean(vad && vad.url !== loadedVadUrl);
  if (reloadVad) {
    const response = await fetch(vad.url);
    if (!response.ok) throw new Error(`VAD model download failed (${response.status}).`);
    const bytes = new Uint8Array(await response.arrayBuffer());
    if (Atomics.load(cancelView, 0)) throw new Error('Transcription cancelled.');
    loadedVadUrl = null;
    moduleInstance.FS.writeFile(vadPath, bytes);
  }
  const samples = message.samples instanceof Float32Array
    ? message.samples
    : new Float32Array(message.samples);
  const pointer = moduleInstance._malloc(samples.byteLength);
  if (!pointer) throw new Error('Could not allocate WebAssembly audio memory.');
  try {
    if (!moduleInstance.HEAPF32) {
      throw new Error(
        'The Emscripten HEAPF32 runtime export is missing. Rebuild the '
        + 'flutter_whisper WebAssembly artifacts.',
      );
    }
    moduleInstance.HEAPF32.set(samples, pointer >> 2);
    moduleInstance.fwCancelView = cancelView;
    moduleInstance.fwOnProgress = (progress) => {
      reply(message.id, { event: 'progress', progress });
    };
    moduleInstance.fwOnSegment = (segment) => {
      reply(message.id, { event: 'segment', segment });
    };
    reply(message.id, { event: 'progress', progress: 0 });
    const argTypes = [
      'number',
      'number',
      'number',
      'string',
      'number',
      'number',
      'string',
      'number',
      'number',
      'number',
      'number',
      ...Array(4).fill('number'),
      'string',
      ...Array(7).fill('number'),
      ...Array(7).fill('number'),
      'string',
      ...Array(4).fill('number'),
    ];
    const result = await moduleInstance.ccall('fw_web_transcribe_v2', 'string', argTypes, [
      context,
      pointer,
      samples.length,
      config.language || 'auto',
      config.translate ? 1 : 0,
      Math.max(1, Math.min(4, config.threads || 1)),
      config.initialPrompt ?? null,
      config.temperature ?? 0,
      config.tokenTimestamps ? 1 : 0,
      config.noContext ? 1 : 0,
      config.singleSegment ? 1 : 0,
      config.beamSearch ? 1 : 0,
      config.beamSize,
      config.beamPatience,
      config.bestOf,
      vad ? vadPath : null,
      reloadVad ? 1 : 0,
      vad?.threshold ?? 0.5,
      vad?.minSpeechMs ?? 250,
      vad?.minSilenceMs ?? 100,
      vad?.maxSpeechSeconds ?? 30,
      vad?.paddingMs ?? 30,
      vad?.samplesOverlap ?? 0.1,
      config.offsetMs,
      config.durationMs,
      config.maxSegmentLength,
      config.splitOnWord ? 1 : 0,
      config.maxTokens,
      config.audioContext,
      config.tinyDiarize ? 1 : 0,
      config.suppressRegex ?? null,
      config.temperatureIncrement,
      config.entropyThreshold,
      config.logProbabilityThreshold,
      config.noSpeechThreshold,
    ], usingWebGpu ? { async: true } : undefined);
    if (Atomics.load(moduleInstance.fwCancelView, 0)) {
      throw new Error('Transcription cancelled.');
    }
    if (!result) throw new Error('whisper.cpp returned an empty WASM result.');
    const parsed = JSON.parse(result);
    if (parsed.error) throw new Error(parsed.error);
    if (reloadVad) loadedVadUrl = vad.url;
    reply(message.id, { event: 'progress', progress: 100 });
    return result;
  } finally {
    moduleInstance.fwCancelView = null;
    moduleInstance.fwOnProgress = null;
    moduleInstance.fwOnSegment = null;
    moduleInstance._free(pointer);
  }
}

self.onmessage = async ({ data: message }) => {
  const id = message.id;
  try {
    switch (message.command) {
      case 'init':
        await initialize(message);
        reply(id, { ok: true, usingWebGpu });
        break;
      case 'transcribe':
        reply(id, { ok: true, result: await transcribe(message) });
        break;
      default:
        throw new Error(`Unknown worker command: ${message.command}`);
    }
  } catch (error) {
    reply(id, { ok: false, error: error?.message || String(error) });
  }
};
