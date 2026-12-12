// Browser audio capture & Web Worker bridge for local Whisper dictation.
//
// Exposed as `window.NudgrSpeech` for `lib/services/speech_input_service_web.dart`.
// Captures microphone audio via standard `navigator.mediaDevices.getUserMedia`
// (which properly prompts for microphone permission in Brave, Firefox, Safari,
// Chrome, and Edge), monitors speech/silence via Web Audio API, resamples to
// exact 16 kHz mono PCM via `OfflineAudioContext`, and transcribes off-thread
// in `whisper_worker.js`.
(function () {
  'use strict';

  const TARGET_SAMPLE_RATE = 16000;
  const SILENCE_RMS_THRESHOLD = 0.016;
  const SILENCE_STOP_MS = 2200;
  const NO_SPEECH_TIMEOUT_MS = 10000;
  const MAX_RECORD_MS = 30000;
  const MIN_WAVEFORM_PEAK = 0.006;

  let worker = null;
  let forceWhisper = false;
  let sessionCounter = 0;
  let activeSession = null;

  function ensureWorker() {
    if (worker) return worker;
    worker = new Worker('whisper_worker.js', { type: 'module' });
    worker.onmessage = (event) => {
      const msg = event.data || {};
      if (!activeSession || msg.id !== activeSession.id) return;

      if (msg.type === 'status') {
        activeSession.onStatus(msg.status);
      } else if (msg.type === 'result') {
        const session = activeSession;
        activeSession = null;
        if (msg.text) {
          session.onResult(msg.text, true);
          session.onStatus('done');
        } else {
          session.onStatus('doneNoResult');
        }
      } else if (msg.type === 'error') {
        const session = activeSession;
        activeSession = null;
        session.onError('whisper_error: ' + (msg.error || 'unknown'));
      }
    };
    worker.onerror = (err) => {
      if (!activeSession) return;
      const session = activeSession;
      activeSession = null;
      session.onError('whisper_worker_error: ' + (err.message || 'failed'));
    };
    return worker;
  }

  function pickMimeType() {
    if (typeof MediaRecorder === 'undefined' || !MediaRecorder.isTypeSupported) {
      return '';
    }
    const candidates = [
      'audio/webm;codecs=opus',
      'audio/webm',
      'audio/ogg;codecs=opus',
      'audio/mp4',
    ];
    for (const mime of candidates) {
      if (MediaRecorder.isTypeSupported(mime)) return mime;
    }
    return '';
  }

  async function decodeTo16kMono(blob) {
    const arrayBuffer = await blob.arrayBuffer();
    if (!arrayBuffer || arrayBuffer.byteLength === 0) {
      return new Float32Array(0);
    }
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    const decodeCtx = new AudioCtx();
    let decoded;
    try {
      decoded = await decodeCtx.decodeAudioData(arrayBuffer);
    } finally {
      decodeCtx.close().catch(() => {});
    }

    if (decoded.sampleRate === TARGET_SAMPLE_RATE && decoded.numberOfChannels === 1) {
      return new Float32Array(decoded.getChannelData(0));
    }

    const targetLength = Math.max(1, Math.ceil(decoded.duration * TARGET_SAMPLE_RATE));
    const offline = new OfflineAudioContext(1, targetLength, TARGET_SAMPLE_RATE);
    const source = offline.createBufferSource();
    source.buffer = decoded;
    source.connect(offline.destination);
    source.start(0);
    const rendered = await offline.startRendering();
    return new Float32Array(rendered.getChannelData(0));
  }

  function cleanupMedia(session) {
    if (!session) return;
    session.recording = false;
    if (session.monitorInterval) {
      clearInterval(session.monitorInterval);
      session.monitorInterval = null;
    }
    if (session.liveAudioCtx) {
      session.liveAudioCtx.close().catch(() => {});
      session.liveAudioCtx = null;
    }
    if (session.stream) {
      for (const track of session.stream.getTracks()) {
        try {
          track.stop();
        } catch (_) {}
      }
      session.stream = null;
    }
  }

  async function shouldUseWhisper() {
    if (forceWhisper) return true;
    const hasWebSpeech = Boolean(
      window.SpeechRecognition || window.webkitSpeechRecognition
    );
    if (!hasWebSpeech) return true;
    try {
      if (navigator.brave && typeof navigator.brave.isBrave === 'function') {
        const brave = await navigator.brave.isBrave();
        if (brave) return true;
      }
    } catch (_) {}
    return false;
  }

  async function start(callbacks) {
    cancel();

    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      callbacks.onError('not_supported');
      return false;
    }

    const id = ++sessionCounter;
    let stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia({
        audio: {
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true,
        },
      });
    } catch (err) {
      const name = (err && err.name) || '';
      if (
        name === 'NotAllowedError' ||
        name === 'PermissionDeniedError' ||
        name === 'SecurityError'
      ) {
        callbacks.onError('not-allowed');
      } else if (name === 'NotFoundError' || name === 'DevicesNotFoundError') {
        callbacks.onError('audio-capture');
      } else {
        callbacks.onError('audio-capture');
      }
      return false;
    }

    // If cancelled while the user was answering the browser permission dialog.
    if (id !== sessionCounter) {
      for (const track of stream.getTracks()) track.stop();
      return false;
    }

    const w = ensureWorker();
    w.postMessage({ type: 'warmup' });

    const mimeType = pickMimeType();
    const chunks = [];
    let recorder;
    try {
      recorder = mimeType
        ? new MediaRecorder(stream, { mimeType })
        : new MediaRecorder(stream);
    } catch (_) {
      for (const track of stream.getTracks()) track.stop();
      callbacks.onError('not_supported');
      return false;
    }

    const session = {
      id,
      stream,
      recorder,
      chunks,
      recording: true,
      aborted: false,
      liveAudioCtx: null,
      monitorInterval: null,
      onStatus: callbacks.onStatus,
      onResult: callbacks.onResult,
      onError: callbacks.onError,
    };
    activeSession = session;

    recorder.ondataavailable = (e) => {
      if (e.data && e.data.size > 0) chunks.push(e.data);
    };

    recorder.onstop = async () => {
      cleanupMedia(session);
      if (session.aborted || !activeSession || activeSession.id !== session.id) {
        return;
      }

      if (chunks.length === 0) {
        activeSession = null;
        session.onStatus('doneNoResult');
        return;
      }

      try {
        session.onStatus('transcribing');
        const blob = new Blob(chunks, { type: recorder.mimeType || 'audio/webm' });
        const pcm16k = await decodeTo16kMono(blob);

        if (!activeSession || activeSession.id !== session.id) return;

        let peak = 0;
        for (let i = 0; i < pcm16k.length; i++) {
          const abs = Math.abs(pcm16k[i]);
          if (abs > peak) peak = abs;
        }

        if (pcm16k.length < 2400 || peak < MIN_WAVEFORM_PEAK) {
          activeSession = null;
          session.onStatus('doneNoResult');
          return;
        }

        ensureWorker().postMessage(
          { type: 'transcribe', id: session.id, audio: pcm16k },
          [pcm16k.buffer]
        );
      } catch (_) {
        if (activeSession && activeSession.id === session.id) {
          activeSession = null;
          session.onError('audio-capture');
        }
      }
    };

    // Set up live RMS silence detection so dictation auto-finishes after the
    // user speaks and pauses (while also allowing manual Stop at any time).
    try {
      const AudioCtx = window.AudioContext || window.webkitAudioContext;
      const audioCtx = new AudioCtx();
      session.liveAudioCtx = audioCtx;
      const source = audioCtx.createMediaStreamSource(stream);
      const analyser = audioCtx.createAnalyser();
      analyser.fftSize = 1024;
      source.connect(analyser);
      const buffer = new Float32Array(analyser.fftSize);

      const startedAt = Date.now();
      let hasSpoken = false;
      let lastSpeechAt = startedAt;

      session.monitorInterval = setInterval(() => {
        if (!session.recording) return;
        const now = Date.now();
        analyser.getFloatTimeDomainData(buffer);
        let sumSq = 0;
        for (let i = 0; i < buffer.length; i++) {
          sumSq += buffer[i] * buffer[i];
        }
        const rms = Math.sqrt(sumSq / buffer.length);

        if (rms >= SILENCE_RMS_THRESHOLD) {
          hasSpoken = true;
          lastSpeechAt = now;
        }

        const elapsed = now - startedAt;
        if (elapsed >= MAX_RECORD_MS) {
          stop();
        } else if (hasSpoken && elapsed >= 800 && now - lastSpeechAt >= SILENCE_STOP_MS) {
          stop();
        } else if (!hasSpoken && elapsed >= NO_SPEECH_TIMEOUT_MS) {
          stop();
        }
      }, 150);
    } catch (_) {
      // If AnalyserNode setup fails, manual Stop button + 30s timeout still work.
      session.monitorInterval = setTimeout(() => stop(), MAX_RECORD_MS);
    }

    recorder.start(200);
    callbacks.onStatus('listening');
    return true;
  }

  function stop() {
    if (!activeSession || !activeSession.recording) return;
    activeSession.recording = false;
    try {
      if (activeSession.recorder && activeSession.recorder.state !== 'inactive') {
        activeSession.recorder.stop();
      } else {
        cleanupMedia(activeSession);
      }
    } catch (_) {
      cleanupMedia(activeSession);
    }
  }

  function cancel() {
    sessionCounter++;
    if (!activeSession) return;
    const session = activeSession;
    activeSession = null;
    session.aborted = true;
    try {
      if (session.recorder && session.recorder.state !== 'inactive') {
        session.recorder.stop();
      }
    } catch (_) {}
    cleanupMedia(session);
  }

  window.NudgrSpeech = {
    shouldUseWhisper,
    forceWhisperFallback: function () {
      forceWhisper = true;
    },
    isListening: function () {
      return Boolean(activeSession && activeSession.recording);
    },
    start,
    stop,
    cancel,
  };
})();
