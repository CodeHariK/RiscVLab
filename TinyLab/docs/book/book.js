"use strict";
// What every chapter's figures share: colours, drawing on a canvas, and
// the Start / Prev / Next stepper.

const MONO = 'ui-monospace, SFMono-Regular, Menlo, Consolas, monospace';
const SANS = 'system-ui, -apple-system, "Segoe UI", sans-serif';
const C = { orange:'#c4620a', blue:'#2a6fdb', green:'#178a4e', purple:'#8a4fd0', red:'#c92a2a',
            ink:'#1f2328', mute:'#5f6b7a', line:'#c9d0d8', soft:'#f5f7f9', now:'#fff3c4' };

const byId = id => document.getElementById(id);
const hex = (n, d = 2) => (n >>> 0).toString(16).padStart(d, '0');
function tint(color, a) {
  const n = parseInt(color.slice(1), 16);
  return `rgba(${n >> 16 & 255},${n >> 8 & 255},${n & 255},${a})`;
}

// A canvas drawn in its own w x h units, sharp on any screen.
function setup(cv, w, h) {
  const dpr = Math.max(window.devicePixelRatio || 1, 2);
  cv.width = Math.round(w * dpr); cv.height = Math.round(h * dpr);
  cv.style.maxWidth = w + 'px'; cv._w = w; cv._h = h;
  const g = cv.getContext('2d');
  g.setTransform(dpr, 0, 0, dpr, 0, 0);
  return g;
}
// Where the mouse is, in the canvas's own units.
function mouse(cv, e) {
  const r = cv.getBoundingClientRect();
  return { x: (e.clientX - r.left) * cv._w / r.width, y: (e.clientY - r.top) * cv._h / r.height };
}
function text(g, s, x, y, { px = 13, mono = false, bold = false, color = C.ink, align = 'left' } = {}) {
  g.font = `${bold ? '600 ' : ''}${px}px ${mono ? MONO : SANS}`;
  g.fillStyle = color; g.textAlign = align; g.textBaseline = 'alphabetic';
  g.fillText(s, x, y);
}
function box(g, x, y, w, h, { fill = '#fff', stroke = C.line, width = 1.2, r = 5 } = {}) {
  g.beginPath();
  if (g.roundRect) g.roundRect(x, y, w, h, r); else g.rect(x, y, w, h);
  g.fillStyle = fill; g.fill();
  g.strokeStyle = stroke; g.lineWidth = width; g.stroke();
}
function line(g, x1, y1, x2, y2, color = C.line, width = 1) {
  g.beginPath(); g.moveTo(x1, y1); g.lineTo(x2, y2);
  g.strokeStyle = color; g.lineWidth = width; g.stroke();
}

// Start / Prev / Next in `controls`, calling draw(step) for 0..last. The
// left and right arrow keys step the figure used (or pointed at) last.
let activeStepper = null;
function stepper(controls, last, draw) {
  const s = { step: 0 };
  const button = (name, to) => {
    const b = document.createElement('button');
    b.type = 'button'; b.textContent = name;
    b.onclick = () => { activeStepper = s; s.go(to()); };
    controls.appendChild(b);
    return b;
  };
  const start = button('Start', () => 0);
  const prev = button('Prev', () => s.step - 1);
  const next = button('Next', () => s.step + 1);
  const count = document.createElement('span');
  count.className = 'count'; controls.appendChild(count);
  s.go = n => {
    s.step = Math.max(0, Math.min(last, n));
    start.disabled = prev.disabled = s.step === 0;
    next.disabled = s.step === last;
    count.textContent = `step ${s.step} / ${last}`;
    draw(s.step);
  };
  controls.closest('figure').addEventListener('pointerenter', () => { activeStepper = s; });
  if (!activeStepper) activeStepper = s;
  s.go(0);
  return s;
}
document.addEventListener('keydown', e => {
  if (!activeStepper || /INPUT|SELECT|TEXTAREA/.test(e.target.tagName)) return;
  if (e.key === 'ArrowRight') activeStepper.go(activeStepper.step + 1);
  else if (e.key === 'ArrowLeft') activeStepper.go(activeStepper.step - 1);
  else return;
  e.preventDefault();
});
