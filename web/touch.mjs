// SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
// SPDX-License-Identifier: GPL-3.0-or-later

// Controls for a touch screen, held sideways. They lie over the canvas and set
// the same input bits as the keyboard and mouse (src/input.lisp), so Lisp
// cannot tell them apart. In play, the left thumb moves with a stick that
// appears where it lands, and the right thumb looks by dragging and has the
// buttons. In menus there is a pad, OK and Back instead.

const FORWARD = 0, BACK = 1, RIGHT = 2, LEFT = 3, FIRE = 4, USE = 5, RELOAD = 6, SPRINT = 11,
  CROUCH = 12, JUMP = 13, AIM = 14, ESCAPE = 15, ENTER = 17, CLICK = 18, UP = 20, DOWN = 21,
  WHEEL_DOWN = 24, MENU_LEFT = 25, MENU_RIGHT = 26;

const LOOK = 1.6;      // turn per pixel dragged, against a mouse's per pixel moved
const RADIUS = 56;     // of the stick, in CSS pixels
const DEAD = 0.35;     // of the radius, before the stick moves you
const RUN = 1.1;       // of the radius: drag past the ring to sprint

// Each button: where it is, which layout has it, and what it does. HOLD is
// held while the finger is down, TOGGLE flips with each tap, PRESS is sent
// once. A finger on a button that LOOKs also turns the view as it slides.
const BUTTONS = {
  fire: { label: 'FIRE', play: true, hold: FIRE, press: [FIRE, CLICK], look: true },
  aim: { label: 'AIM', play: true, toggle: AIM, look: true },
  jump: { label: 'JUMP', play: true, press: [JUMP] },
  crouch: { label: 'DUCK', play: true, toggle: CROUCH },
  reload: { label: 'RELOAD', play: true, press: [RELOAD] },
  use: { label: 'USE', play: true, press: [USE] },
  weapon: { label: 'SWAP', play: true, press: [WHEEL_DOWN] },
  pause: { label: 'II', play: true, press: [ESCAPE] },
  up: { label: '▲', press: [UP] },
  down: { label: '▼', press: [DOWN] },
  left: { label: '◀', press: [MENU_LEFT] },
  right: { label: '▶', press: [MENU_RIGHT] },
  ok: { label: 'OK', press: [ENTER] },
  back: { label: 'BACK', press: [ESCAPE] },
};

const STYLE = `
#touch { position: fixed; inset: 0; touch-action: none; user-select: none; -webkit-user-select: none;
  -webkit-touch-callout: none; -webkit-tap-highlight-color: transparent; font: 600 13px/1 system-ui, sans-serif;
  --l: env(safe-area-inset-left, 0px); --r: env(safe-area-inset-right, 0px); --b: env(safe-area-inset-bottom, 0px); }
#touch[hidden] { display: none; }
#touch [data-b] { position: absolute; display: grid; place-items: center; box-sizing: border-box;
  width: var(--s, 60px); height: var(--s, 60px); border-radius: 50%; color: #dce8ea;
  background: rgb(10 22 26 / 0.35); border: 2px solid rgb(185 199 201 / 0.45); }
#touch [data-b].down, #touch [data-b].on { background: rgb(80 200 190 / 0.4); border-color: #7fe0d6; }
#touch[data-mode=play] [data-b]:not(.play), #touch[data-mode=menu] [data-b].play { display: none; }
/* Clear of the ammo count in the bottom right corner. */
#touch [data-b=fire] { --s: 88px; right: calc(20px + var(--r)); bottom: calc(96px + var(--b)); }
#touch [data-b=aim] { right: calc(120px + var(--r)); bottom: calc(110px + var(--b)); }
#touch [data-b=jump] { right: calc(34px + var(--r)); top: 76px; }
#touch [data-b=reload] { --s: 56px; right: calc(124px + var(--r)); bottom: calc(24px + var(--b)); }
#touch [data-b=crouch] { right: calc(196px + var(--r)); bottom: calc(24px + var(--b)); }
#touch [data-b=use] { --s: 68px; right: calc(194px + var(--r)); bottom: calc(100px + var(--b)); }
#touch [data-b=weapon] { --s: 44px; right: calc(88px + var(--r)); top: 16px; }
#touch [data-b=pause] { --s: 44px; right: calc(32px + var(--r)); top: 16px; }
#touch [data-b=up] { --s: 52px; left: calc(76px + var(--l)); bottom: calc(128px + var(--b)); }
#touch [data-b=down] { --s: 52px; left: calc(76px + var(--l)); bottom: calc(24px + var(--b)); }
#touch [data-b=left] { --s: 52px; left: calc(24px + var(--l)); bottom: calc(76px + var(--b)); }
#touch [data-b=right] { --s: 52px; left: calc(128px + var(--l)); bottom: calc(76px + var(--b)); }
#touch [data-b=ok] { --s: 80px; right: calc(24px + var(--r)); bottom: calc(40px + var(--b)); }
#touch [data-b=back] { right: calc(124px + var(--r)); bottom: calc(28px + var(--b)); }
#touch .stick { position: absolute; width: ${2 * RADIUS}px; height: ${2 * RADIUS}px; margin: -${RADIUS}px;
  border-radius: 50%; border: 2px solid rgb(185 199 201 / 0.4); pointer-events: none; }
#touch .stick.run { border-color: #7fe0d6; }
#touch .knob { position: absolute; left: 50%; top: 50%; width: 48px; height: 48px; margin: -24px;
  border-radius: 50%; background: rgb(185 199 201 / 0.45); }
#touch .turn { position: absolute; inset: 0; display: none; place-items: center; background: #060a0c;
  color: #b9c7c9; font: 18px system-ui, sans-serif; }
@media (orientation: portrait) { #touch .turn { display: grid; } }
`;

// PRESS(...bits) sends bits once, HOLD(bit, down) holds or lets go, and
// LOOK(dx, dy) turns the view by that many mouse pixels. UNLOCK is the
// page's first-touch handler, which is true if it took the touch for itself.
export function touchControls({ press, hold, look, unlock }) {
  const style = document.createElement('style');
  style.textContent = STYLE;
  document.head.append(style);
  const root = document.createElement('div');
  root.id = 'touch';
  root.hidden = true;
  root.dataset.mode = 'menu';
  for (const [name, b] of Object.entries(BUTTONS)) {
    const element = document.createElement('div');
    element.dataset.b = name;
    element.textContent = b.label;
    if (b.play) element.classList.add('play');
    root.append(element);
    b.element = element;
  }
  const stick = Object.assign(document.createElement('div'), { className: 'stick', hidden: true });
  stick.append(Object.assign(document.createElement('div'), { className: 'knob' }));
  const turn = Object.assign(document.createElement('div'), { className: 'turn', textContent: 'Turn your phone sideways' });
  root.append(stick, turn);
  document.body.append(root);

  // What each finger is doing, by pointer id.
  const fingers = new Map();
  const playing = () => root.dataset.mode === 'play';

  function steer(finger, x, y) {
    let dx = x - finger.x, dy = y - finger.y;
    const distance = Math.hypot(dx, dy);
    const run = distance > RUN * RADIUS;
    if (distance > RADIUS) { dx *= RADIUS / distance; dy *= RADIUS / distance; }
    stick.firstChild.style.transform = `translate(${dx}px, ${dy}px)`;
    stick.classList.toggle('run', run);
    hold(FORWARD, dy < -DEAD * RADIUS);
    hold(BACK, dy > DEAD * RADIUS);
    hold(RIGHT, dx > DEAD * RADIUS);
    hold(LEFT, dx < -DEAD * RADIUS);
    hold(SPRINT, run);
  }
  function stop() {
    stick.hidden = true;
    for (const bit of [FORWARD, BACK, RIGHT, LEFT, SPRINT]) hold(bit, false);
  }

  function letGo(id) {
    const finger = fingers.get(id);
    if (!finger) return;
    fingers.delete(id);
    if (finger.stick) stop();
    if (finger.button) {
      finger.button.element.classList.remove('down');
      if (finger.button.hold !== undefined) hold(finger.button.hold, false);
    }
  }

  // Lets go of everything, and of the toggles too.
  function reset() {
    for (const id of [...fingers.keys()]) letGo(id);
    for (const b of Object.values(BUTTONS)) {
      if (b.toggle === undefined) continue;
      b.on = false;
      b.element.classList.remove('on');
      hold(b.toggle, false);
    }
  }

  let wide = false;
  function widen() {
    // Not every browser has these, and none of them must work.
    if (wide || document.fullscreenElement) return;
    wide = true;
    document.documentElement.requestFullscreen?.({ navigationUI: 'hide' })
      .then(() => screen.orientation?.lock?.('landscape'))
      .catch(() => {});
  }

  root.addEventListener('pointerdown', (event) => {
    // A mouse has the canvas, under the controls.
    if (event.pointerType === 'mouse') { show(false); return; }
    event.preventDefault();
    widen();
    if (unlock()) return;
    root.setPointerCapture(event.pointerId);
    const { clientX: x, clientY: y } = event;
    const element = event.target.closest?.('[data-b]');
    if (element) {
      const button = BUTTONS[element.dataset.b];
      element.classList.add('down');
      if (button.toggle !== undefined) {
        button.on = !button.on;
        element.classList.toggle('on', button.on);
        hold(button.toggle, button.on);
      }
      if (button.hold !== undefined) hold(button.hold, true);
      if (button.press) press(...button.press);
      navigator.vibrate?.(8);
      fingers.set(event.pointerId, { button, x, y });
    } else if (!playing()) {
      // Nothing to do between the buttons of a menu.
    } else if (x < innerWidth / 2 && ![...fingers.values()].some((f) => f.stick)) {
      stick.hidden = false;
      stick.style.left = `${x}px`;
      stick.style.top = `${y}px`;
      stick.firstChild.style.transform = '';
      fingers.set(event.pointerId, { stick: true, x, y });
    } else {
      fingers.set(event.pointerId, { looking: true, x, y });
    }
  });
  root.addEventListener('pointermove', (event) => {
    const finger = fingers.get(event.pointerId);
    if (!finger) return;
    const { clientX: x, clientY: y } = event;
    if (finger.stick) steer(finger, x, y);
    else if (finger.looking || finger.button?.look) {
      look(LOOK * (x - finger.x), LOOK * (y - finger.y));
      finger.x = x;
      finger.y = y;
    }
  });
  for (const type of ['pointerup', 'pointercancel', 'lostpointercapture']) {
    root.addEventListener(type, (event) => letGo(event.pointerId));
  }
  root.addEventListener('contextmenu', (event) => event.preventDefault());

  function show(on) {
    if (root.hidden === !on) return;
    if (!on) reset();
    root.hidden = !on;
  }
  // Show the controls from the first touch, and before it on a phone.
  addEventListener('pointerdown', (event) => { if (event.pointerType === 'touch') show(true); }, { capture: true });
  if (matchMedia('(pointer: coarse)').matches) show(true);

  return {
    // PLAY is true while the game wants the mouse, in a mission.
    mode(play) {
      const mode = play ? 'play' : 'menu';
      if (root.dataset.mode === mode) return;
      reset();
      root.dataset.mode = mode;
    },
    reset,
    get shown() { return !root.hidden; },
  };
}
