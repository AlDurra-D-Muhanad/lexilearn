/**
 * LexiLearn translation runtime page module.
 *
 * Runs inside a hidden Android WebView on the virtual origin
 * https://lexilearn.invalid. Every request is served by
 * TranslatorWebHost.shouldInterceptRequest from APK assets or app-private
 * files; this module never talks to the real network and never lets the
 * upstream TranslatorBacking query its default remote model registry.
 *
 * Protocol with the Android host (window.LexiHost.postMessage, JSON strings):
 *   page  -> host : {"type":"ready"}
 *   page  -> host : {"type":"fatal","error":"..."}                (index.html)
 *   page  -> host : {"type":"result","id":"...","text":"..."}
 *   page  -> host : {"type":"result","id":"...","error":"..."}
 *   host  -> page : window.LexiRuntime.translate({id, from, to, text, files})
 */

import { TranslatorBacking } from './translator.js';

/** How long a worker may take to boot before a queued job reports an error. */
const WORKER_START_TIMEOUT_MS = 60000;

/**
 * Upstream TranslatorBacking with the remote registry disabled.
 *
 * TranslatorBacking's constructor starts loadModelRegistery(), whose default
 * implementation fetches https://bergamot.s3.amazonaws.com/models/index.json.
 * LexiLearn never uses that registry: model files are always passed in by URL
 * from the device. Returning an empty list here keeps the promise resolved
 * without any fetch, so no request can ever leave the virtual origin.
 */
class LexiBacking extends TranslatorBacking {
  constructor(options) {
    super(options);
  }

  async loadModelRegistery() {
    return [];
  }
}

function describeError(error) {
  if (error && typeof error === 'object') {
    if (typeof error.message === 'string' && error.message.length > 0) {
      return error.message;
    }
  }
  try {
    return String(error);
  } catch (_) {
    return 'Unknown translator error';
  }
}

function withTimeout(promise, ms, message) {
  let timer = null;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(message)), ms);
  });
  return Promise.race([promise, timeout]).finally(() => {
    if (timer !== null) clearTimeout(timer);
  });
}

/** Post one JSON message to the Android host; never throws. */
function send(message) {
  try {
    const host = window.LexiHost;
    if (host && typeof host.postMessage === 'function') {
      host.postMessage(JSON.stringify(message));
    } else if (window.console) {
      console.warn('LexiHost bridge unavailable; dropped runtime message:', message.type);
    }
  } catch (error) {
    if (window.console) console.error('Failed to post runtime message:', error);
  }
}

// --- Worker lifecycle ------------------------------------------------------

/** @type {Promise<{worker: Worker, exports: object}> | null} */
let workerPromise = null;

/**
 * Lazily boots the single Bergamot worker (loads the WASM binary inside it).
 * If booting fails, the next call tries again with a fresh worker.
 */
async function getWorker() {
  if (!workerPromise) {
    const backing = new LexiBacking({
      useNativeIntGemm: false,
      cacheSize: 0,
      downloadTimeout: 0,
    });
    workerPromise = withTimeout(
      backing.loadWorker(),
      WORKER_START_TIMEOUT_MS,
      'Translator worker did not start in time',
    );
  }
  try {
    return await workerPromise;
  } catch (error) {
    workerPromise = null;
    throw error;
  }
}

// --- Model loading ---------------------------------------------------------

/** The single model currently loaded in the worker: {key, from, to} | null. */
let loadedModel = null;

function validateRequest(request) {
  if (!request || typeof request !== 'object') {
    throw new Error('Invalid translation request');
  }
  const { from, to, text, files } = request;
  if (typeof from !== 'string' || from.length === 0) {
    throw new Error('Invalid source language');
  }
  if (typeof to !== 'string' || to.length === 0) {
    throw new Error('Invalid target language');
  }
  if (typeof text !== 'string') {
    throw new Error('Invalid translation text');
  }
  if (!files || typeof files !== 'object') {
    throw new Error('Missing model files');
  }
  if (typeof files.model !== 'string' || files.model.length === 0) {
    throw new Error('Missing model file URL');
  }
  if (typeof files.shortlist !== 'string' || files.shortlist.length === 0) {
    throw new Error('Missing shortlist file URL');
  }
  if (
    !Array.isArray(files.vocabs) ||
    files.vocabs.length === 0 ||
    !files.vocabs.every((url) => typeof url === 'string' && url.length > 0)
  ) {
    throw new Error('Missing vocabulary file URL');
  }
}

/** Resolve a root-relative URL against this page and require the app origin. */
function resolveSameOrigin(url, label) {
  let resolved;
  try {
    resolved = new URL(url, window.location.href);
  } catch (_) {
    throw new Error(`Invalid ${label} URL`);
  }
  if (resolved.origin !== window.location.origin) {
    throw new Error(`Refusing to load ${label} from outside the app`);
  }
  return resolved.href;
}

async function fetchModelFile(url, label) {
  const href = resolveSameOrigin(url, label);
  const response = await fetch(href, { cache: 'no-store', credentials: 'omit' });
  if (!response.ok) {
    throw new Error(`Could not load ${label} (HTTP ${response.status})`);
  }
  return response.arrayBuffer();
}

/**
 * Makes sure the worker holds the model for `key`, swapping models first if
 * another one is loaded. Only one model (~31 MB in WASM memory) is kept alive
 * at a time: the old one is freed before the next one's files are fetched.
 */
async function ensureModel(from, to, key, files) {
  const { exports } = await getWorker();

  if (loadedModel && loadedModel.key !== key) {
    const previous = loadedModel;
    loadedModel = null;
    await exports.freeTranslationModel({ from: previous.from, to: previous.to });
  }

  if (loadedModel && loadedModel.key === key) {
    return exports;
  }

  let model = null;
  let shortlist = null;
  let vocabs = null;
  try {
    [model, shortlist, vocabs] = await Promise.all([
      fetchModelFile(files.model, 'model'),
      fetchModelFile(files.shortlist, 'shortlist'),
      Promise.all(
        files.vocabs.map((url, index) => fetchModelFile(url, `vocabulary ${index + 1}`)),
      ),
    ]);
    await exports.loadTranslationModel({ from, to }, { model, shortlist, vocabs, config: {} });
    loadedModel = { key, from, to };
  } catch (error) {
    // Drop any half-loaded model so a later request can retry cleanly.
    try {
      await exports.freeTranslationModel({ from, to });
    } catch (_) {
      // Nothing was registered for this language pair.
    }
    loadedModel = null;
    throw error;
  } finally {
    // The worker copied the bytes into WASM memory; release the JS-side
    // buffers so they can be garbage collected.
    model = null;
    shortlist = null;
    vocabs = null;
  }
  return exports;
}

async function translateNow(request) {
  validateRequest(request);
  const { from, to, text, files } = request;
  const key = `${from}>${to}|${files.model}`;
  const exports = await ensureModel(from, to, key, files);
  const responses = await exports.translate({
    models: [{ from, to }],
    texts: [{ text, html: false }],
  });
  const first = Array.isArray(responses) ? responses[0] : null;
  const translated = first && first.target ? first.target.text : null;
  if (typeof translated !== 'string') {
    throw new Error('Translator returned an unexpected response');
  }
  return translated;
}

// --- Serialized public API -------------------------------------------------

/**
 * All translate jobs run one at a time so the single worker never has two
 * calls in flight and model swapping can never race with a translation.
 */
let queueTail = Promise.resolve();

function enqueue(job) {
  const run = queueTail.then(job);
  // Keep the chain alive no matter how the previous job ended.
  queueTail = run.then(() => undefined, () => undefined);
  return run;
}

window.LexiRuntime = {
  /**
   * @param {{id: string, from: string, to: string, text: string,
   *          files: {model: string, shortlist: string, vocabs: string[]}}} request
   */
  translate(request) {
    const id = request && request.id;
    enqueue(async () => {
      let message;
      try {
        const text = await translateNow(request);
        message = { type: 'result', id, text };
      } catch (error) {
        message = { type: 'result', id, error: describeError(error) };
      }
      send(message);
    });
  },
};

// The runtime is installed and the module evaluated: tell the host it is ready.
send({ type: 'ready' });
