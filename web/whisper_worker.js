// Dedicated Web Worker running quantized Whisper (`onnx-community/whisper-tiny`)
// locally in the browser via ONNX Runtime WebAssembly (`@huggingface/transformers`).
//
// Used automatically on browsers that disable or omit the Web Speech API
// (such as Brave and Firefox) so voice dictation works with zero backend cost
// and full on-device privacy.

import {
  pipeline,
  env,
} from 'https://cdn.jsdelivr.net/npm/@huggingface/transformers@3.3.3/dist/transformers.min.js';

env.allowLocalModels = false;
env.backends.onnx.wasm.wasmPaths =
  'https://cdn.jsdelivr.net/npm/@huggingface/transformers@3.3.3/dist/';
// Keep single-threaded inside this dedicated worker: avoids requiring COOP/COEP
// SharedArrayBuffer headers (which break Google OAuth popups) and avoids
// spawning cross-origin sub-workers from cdn.jsdelivr.net.
env.backends.onnx.wasm.numThreads = 1;
env.backends.onnx.wasm.proxy = false;

const MODEL_ID = 'onnx-community/whisper-tiny';
const NOISE_TAG_RE =
  /\[(?:BLANK_AUDIO|blank audio|inaudible|music|silence|applause|laughter)\]|\((?:blank audio|inaudible|music|silence|upbeat music)\)/gi;

let transcriberPromise = null;
let modelReady = false;

async function ensureTranscriber(requestId) {
  if (modelReady && transcriberPromise) {
    return transcriberPromise;
  }
  if (requestId) {
    self.postMessage({ type: 'status', id: requestId, status: 'loading_model' });
  }
  if (!transcriberPromise) {
    transcriberPromise = pipeline('automatic-speech-recognition', MODEL_ID, {
      device: 'wasm',
      dtype: 'q8',
    })
      .then((instance) => {
        modelReady = true;
        self.postMessage({ type: 'ready' });
        return instance;
      })
      .catch((err) => {
        transcriberPromise = null;
        modelReady = false;
        throw err;
      });
  }
  return transcriberPromise;
}

self.onmessage = async (event) => {
  const data = event.data || {};
  if (data.type === 'warmup') {
    try {
      await ensureTranscriber(0);
    } catch (_) {
      // Defer user-visible error until an actual transcription request fails.
    }
    return;
  }

  if (data.type === 'transcribe') {
    const id = data.id;
    const audio = data.audio;
    try {
      const transcriber = await ensureTranscriber(id);
      self.postMessage({ type: 'status', id, status: 'transcribing' });

      const result = await transcriber(audio, {
        language: 'en',
        task: 'transcribe',
        chunk_length_s: 30,
        stride_length_s: 5,
      });

      const rawText = result && typeof result.text === 'string' ? result.text : '';
      const cleaned = rawText.replace(NOISE_TAG_RE, '').replace(/\s+/g, ' ').trim();
      self.postMessage({ type: 'result', id, text: cleaned });
    } catch (err) {
      const msg = err && err.message ? err.message : String(err);
      self.postMessage({ type: 'error', id, error: msg });
    }
  }
};
