// SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
// SPDX-License-Identifier: GPL-3.0-or-later

// Plays the ring of interleaved stereo samples that the game fills.
const HEARD = 7, MIXED = 8;
registerProcessor('low-water', class extends AudioWorkletProcessor {
  constructor({ processorOptions: { state, sound } }) {
    super();
    Object.assign(this, { state, sound, gaps: 0, playing: false });
  }
  process(_, [[left, right]]) {
    const { state, sound } = this;
    const heard = Atomics.load(state, HEARD);
    const n = Math.min(left.length, ((Atomics.load(state, MIXED) - heard) | 0) >> 1);
    for (let i = 0; i < n; i++) {
      left[i] = sound[(heard + 2 * i) & (sound.length - 1)];
      right[i] = sound[(heard + 2 * i + 1) & (sound.length - 1)];
    }
    Atomics.store(state, HEARD, (heard + 2 * n) | 0);
    if (n === left.length) this.playing = true;
    else if (this.playing) this.port.postMessage(++this.gaps);
    return true;
  }
});
