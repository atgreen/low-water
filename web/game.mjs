// SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
// SPDX-License-Identifier: GPL-3.0-or-later

// The page's half of src/platform/browser.lisp. Lisp runs in a worker. This
// draws the commands that it sends, and gives it input and a place for sound.
import { RING, SHOWN, WORDS, cost } from './shared.mjs';
import { touchControls } from './touch.mjs';

const [HELD, PRESSED, DX, DY, WIDTH, HEIGHT, DONE, , , READY, TRACK, SAMPLES] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const view = document.getElementById('view');
const status = document.getElementById('state');
const say = (text) => { status.textContent = text; };
const stats = { frames: 0, late: 0, floats: 0, draw: 0, log: '' };
globalThis.lowWaterStats = stats;

// ------------------------------------------------------------- drawing

let gl, methods, state, sound, broken = false;
const objects = new Map([[0, null]]);
const text = new TextDecoder('utf-16le');

function fail(message) {
  broken = true;
  console.error(message);
  say(message);
}

// Each reader takes one argument from the data, which AT indexes.
let at = 0;
const object = (data) => objects.get(data[at++]);
const list = (data) => { const n = data[at++]; at += n; return data.subarray(at - n, at); };
const readers = {
  i: (data) => data[at++],
  f: (data) => data[at++],
  b: (data) => data[at++] !== 0,
  d: list,
  n: (data) => Int32Array.from(list(data)),
  s: (data) => text.decode(Uint16Array.from(list(data))),
  B: object, T: object, P: object, S: object, F: object, R: object, V: object, U: object,
};

function method([name, result, kinds]) {
  const take = [...kinds].map((kind) => readers[kind]);
  const f = gl[name].bind(gl);
  if (result) {
    return (data) => { const id = data[at++]; objects.set(id, f(...take.map((t) => t(data)))); };
  }
  if (name === 'linkProgram') {
    return (data) => {
      const program = object(data);
      f(program);
      if (gl.getProgramParameter(program, gl.LINK_STATUS)) return;
      const logs = gl.getAttachedShaders(program).map((s) => gl.getShaderInfoLog(s));
      fail(`The graphics driver refused a shader.\n${[gl.getProgramInfoLog(program), ...logs].join('\n')}`);
    };
  }
  if (name.startsWith('delete')) {
    return (data) => { const id = data[at++]; f(objects.get(id)); objects.delete(id); };
  }
  return (data) => { f(...take.map((t) => t(data))); };
}

function draw(data) {
  for (at = 0; at < data.length;) methods[data[at++]](data);
}

// Lisp's messages, in order. A frame ends at each { present }.
// ?draw=off throws the commands away as they come, to time Lisp alone.
const drawing = new URLSearchParams(location.search).get('draw') !== 'off';
let queue = [];
function frame() {
  if (drawing) requestAnimationFrame(frame);
  const end = queue.findIndex((m) => m.present);
  if (end < 0) { stats.late++; return; }
  const began = performance.now();
  for (const { commands } of queue.splice(0, end + 1)) {
    if (!commands || broken) continue;
    stats.floats += commands.length;
    if (drawing || stats.frames < 1) draw(commands);
  }
  if (stats.frames < 3 || stats.frames % 600 === 0) {
    const error = gl.getError();
    if (error) fail(`WebGL error 0x${error.toString(16)} in frame ${stats.frames}`);
  }
  stats.draw += performance.now() - began;
  stats.frames++;
  if (stats.frames === 1) say(audible() ? '' : touch?.shown ? 'Tap to turn on the sound' : 'Click or press a key to turn on the sound');
  Atomics.add(state, DONE, 1);
  Atomics.notify(state, DONE);
}

function resize() {
  const scale = Number(new URLSearchParams(location.search).get('scale') ?? 1);
  view.width = Math.max(8, Math.round(view.clientWidth * scale));
  view.height = Math.max(8, Math.round(view.clientHeight * scale));
  Atomics.store(state, WIDTH, view.width);
  Atomics.store(state, HEIGHT, view.height);
}

function open(game) {
  ({ state, sound } = game);
  gl = view.getContext('webgl2', { antialias: false, alpha: false, preserveDrawingBuffer: true });
  let ready = 2;
  if (!gl) fail('Low Water needs WebGL 2.');
  else if (!gl.getExtension('EXT_color_buffer_float')) fail('Low Water needs floating-point render targets.');
  else {
    methods = game.signatures.map(method);
    resize();
    addEventListener('resize', resize);
    listen();
    startSound();
    requestAnimationFrame(frame);
    ready = 1;
    loadMusic(game).catch((error) => console.warn(`Music: ${error}`));
  }
  Atomics.store(state, READY, ready);
  Atomics.notify(state, READY);
}

// --------------------------------------------------------------- input

// Bits of src/desktop.lisp.
const held = {
  KeyW: 0, KeyS: 1, KeyD: 2, KeyA: 3, ShiftLeft: 11, ShiftRight: 11, ControlLeft: 12, ControlRight: 12, KeyC: 12,
};
const pressed = {
  KeyE: 5, KeyR: 6, Digit1: 8, Digit2: 9, Digit3: 16, Digit4: 27, Backspace: 10, Space: 13, Escape: 15, Enter: 17,
  NumpadEnter: 17, KeyQ: 19, ArrowUp: 20, ArrowDown: 21, ArrowLeft: 25, ArrowRight: 26,
};
const CLOSE = 7, FIRE = 4, AIM = 14, CLICK = 18, FOCUS_LOST = 22, WHEEL_UP = 23, WHEEL_DOWN = 24, PAUSE = 15;
let wanted = false;       // whether the game wants the mouse
const press = (...bits) => { for (const bit of bits) Atomics.or(state, PRESSED, 1 << bit); };
const hold = (bit, down) => { if (down) Atomics.or(state, HELD, 1 << bit); else Atomics.and(state, HELD, ~(1 << bit)); };

globalThis.lowWaterQuit = () => press(CLOSE);

function capture(on) {
  wanted = stats.mouse = on;
  touch?.mode(on);
  if (!on) document.exitPointerLock();
  // A browser may refuse until the next click. A touch screen has no mouse.
  else if (!touch?.shown) view.requestPointerLock()?.catch?.(() => {});
}

let touch = null;
function listen() {
  touch = touchControls({
    press, hold, unlock,
    look: (dx, dy) => {
      Atomics.add(state, DX, Math.round(dx * 16));
      Atomics.add(state, DY, Math.round(dy * 16));
    },
  });
  addEventListener('keydown', (event) => {
    if (event.metaKey || event.code === 'F5' || event.code === 'F12') return;
    if (event.code === 'F11') return;
    event.preventDefault();
    if (unlock()) return;
    if (event.code in held) hold(held[event.code], true);
    if (event.code in pressed && !event.repeat) press(pressed[event.code]);
  });
  addEventListener('keyup', (event) => { if (event.code in held) hold(held[event.code], false); });
  view.addEventListener('mousedown', (event) => {
    view.focus();
    if (unlock()) return;
    if (wanted && !document.pointerLockElement) { capture(true); return; }
    if (event.button === 0) { hold(FIRE, true); press(FIRE, CLICK); }
    if (event.button === 2) hold(AIM, true);
  });
  addEventListener('mouseup', (event) => {
    if (event.button === 0) hold(FIRE, false);
    if (event.button === 2) hold(AIM, false);
  });
  view.addEventListener('contextmenu', (event) => event.preventDefault());
  view.addEventListener('mousemove', (event) => {
    if (!document.pointerLockElement) return;
    Atomics.add(state, DX, Math.round(event.movementX * 16));
    Atomics.add(state, DY, Math.round(event.movementY * 16));
  });
  view.addEventListener('wheel', (event) => {
    event.preventDefault();
    if (event.deltaY) press(event.deltaY < 0 ? WHEEL_UP : WHEEL_DOWN);
  }, { passive: false });
  addEventListener('blur', () => { touch.reset(); Atomics.store(state, HELD, 0); press(FOCUS_LOST); });
  // The browser keeps the Escape that frees the mouse to itself.
  document.addEventListener('pointerlockchange', () => {
    if (!document.pointerLockElement && wanted) press(PAUSE);
  });
}

// --------------------------------------------------------------- sound

// Most browsers keep a page silent until the player does something. So the
// first click or key only turns on the sound, and the title has its music.
let context, unlocked = false;
const audible = () => unlocked || context?.state === 'running';
function unlock() {
  context?.resume();
  if (audible()) { unlocked = true; return false; }
  unlocked = true;
  if (!broken && stats.frames) say('');
  return true;
}
async function startSound() {
  context = new AudioContext({ sampleRate: 48000 });
  // The browser may allow it, but says so later.
  context.onstatechange = () => { if (audible() && !unlocked && !broken && stats.frames) { unlocked = true; say(''); } };
  await context.audioWorklet.addModule('sound.mjs');
  const node = new AudioWorkletNode(context, 'low-water', { outputChannelCount: [2], processorOptions: { state, sound } });
  node.port.onmessage = ({ data }) => { stats.gaps = data; };
  node.connect(context.destination);
}

// Fetches the score, which tools/web-music.sh makes. Lisp takes one piece at
// a time and mixes it. Without the files the game has no music.
const pause = (ms) => new Promise((done) => setTimeout(done, ms));
async function loadMusic({ music, tracks }) {
  const decoder = new OfflineAudioContext(2, 1, 48000);
  for (const [index, name] of tracks.entries()) {
    const response = await fetch(`music/${name}.opus`);
    if (!response.ok) throw new Error(`${name}: ${response.status} ${response.statusText}`);
    const decoded = await decoder.decodeAudioData(await response.arrayBuffer());
    const left = decoded.getChannelData(0), right = decoded.getChannelData(1);
    if (2 * left.length > music.length) throw new Error(`${name} is too long`);
    while (Atomics.load(state, TRACK)) await pause(20);
    for (let i = 0; i < left.length;) {
      // In parts, so that no frame waits long.
      for (const end = Math.min(left.length, i + (1 << 17)); i < end; i++) {
        music[2 * i] = Math.max(-32768, Math.min(32767, Math.round(32768 * left[i])));
        music[2 * i + 1] = Math.max(-32768, Math.min(32767, Math.round(32768 * right[i])));
      }
      await pause(0);
    }
    state[SAMPLES] = 2 * left.length;
    Atomics.store(state, TRACK, index + 1);
    stats.tracks = index + 1;
  }
}

// ------------------------------------------------------------- storage

// Lisp's files live in the worker's memory. The worker reports each file it
// writes or removes, and this keeps them in IndexedDB for the next visit, so
// the campaign progress in src/progress.lisp survives a reload.
let files = null;
const request = (r) => new Promise((done, failed) => {
  r.onsuccess = () => done(r.result);
  r.onerror = () => failed(r.error);
});
async function openFiles() {
  const opening = indexedDB.open('low-water', 1);
  opening.onupgradeneeded = () => opening.result.createObjectStore('files');
  files = await request(opening);
  const store = files.transaction('files').objectStore('files');
  const [paths, contents] = await Promise.all([request(store.getAllKeys()), request(store.getAll())]);
  return paths.map((path, i) => [path, contents[i]]);
}
function keep(path, bytes) {
  if (!files) return;
  const store = files.transaction('files', 'readwrite').objectStore('files');
  if (bytes) store.put(bytes, path);
  else store.delete(path);
}

// -------------------------------------------------------------- worker

async function start() {
  // Without storage, as in a private window, the game still runs.
  const saved = await openFiles().catch((error) => { console.warn(`Saved files: ${error}`); return []; });
  const control = new Int32Array(new SharedArrayBuffer(4 * WORDS));
  const input = new Uint8Array(new SharedArrayBuffer(RING));
  const worker = new Worker('worker.mjs', { type: 'module' });
  const decoder = new TextDecoder();
  worker.onerror = (event) => fail(event.message);
  worker.onmessage = ({ data }) => {
    if (data.commands || data.present) {
      queue.push(data);
      if (!drawing && data.present) frame();
    }
    else if (data.game) open(data.game);
    else if (data.capture !== undefined) capture(data.capture);
    else if (data.path !== undefined) keep(data.path, data.bytes);
    else if (data.fd !== undefined && data.bytes) {
      const line = decoder.decode(data.bytes);
      stats.log += line;
      console.log(line);
      Atomics.add(control, SHOWN, cost(data.bytes));
      Atomics.notify(control, SHOWN);
    } else if (data.progress) say(`Loading ${(data.progress / 1e6).toFixed(0)} MB`);
    else if (data.started) say('Starting…');
    else if (data.exit !== undefined) { document.exitPointerLock(); say('Low Water has ended. Reload the page to play again.'); }
    else if (data.failure) fail(data.failure);
  };
  const args = new URLSearchParams(location.search).getAll('arg');
  worker.postMessage({ control, input, url: new URL('low-water.gz', location.href).href, saved, args });
}

if (crossOriginIsolated) await start();
else if ('serviceWorker' in navigator && isSecureContext) {
  // Shared memory needs headers that isolate.js adds from the next load on.
  // The browser may keep this copy of the page, and show it again later.
  addEventListener('pageshow', (event) => { if (event.persisted) location.reload(); });
  await navigator.serviceWorker.register('isolate.js');
  await navigator.serviceWorker.ready;
  if (sessionStorage.getItem('isolated')) fail('This browser does not let the page use shared memory.');
  else { sessionStorage.setItem('isolated', '1'); location.reload(); }
} else fail('Open this page over HTTPS or from localhost.');
