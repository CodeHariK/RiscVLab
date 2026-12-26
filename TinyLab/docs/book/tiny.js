"use strict";
// Tiny: Chapter 0's made-up computer. 20 boxes of memory, one register
// (A), and pc, the number of the box the next instruction is in. An
// instruction is a number: its hundreds say what to do, the rest which
// box. (112: 1 is load, box 12.)

const TINY_BOXES = 20;
const TINY_OPS = ['stop', 'load', 'store', 'add', 'subtract', 'print', 'jump'];

// "load 12", or '' if the number isn't an instruction.
function tinyMeans(n) {
  const op = Math.floor(n / 100), at = n % 100;
  if (n === 0) return 'stop';
  if (n === 500) return 'print A';
  if (n < 100 || op > 6 || op === 5 || at >= TINY_BOXES) return '';
  return op === 6 ? `jump to ${at}` : `${TINY_OPS[op]} ${at}`;
}

const tinyStart = mem => ({ mem: [...mem], a: 0, pc: 0, out: [], phase: 'ready', inst: null, at: null,
                            read: -1, changed: -1, aChanged: false, stopped: false, wrong: -1,
                            trip: null, trips: 0,  // a number on its way: {box, value, to: 'inst' or 'a', store}
                            say: 'Nothing has run yet. pc is 0: the program starts in box 0.' });

// The machine after one more step: fetch, decode, then execute.
function tinyStep(s) {
  if (s.stopped) return s;
  const n = { ...s, mem: [...s.mem], out: [...s.out], read: -1, changed: -1, aChanged: false, trip: null };
  const trip = t => { n.trip = t; n.trips++; };
  const stop = (say, wrong = -1) => { n.stopped = true; n.say = say; n.wrong = wrong; return n; };
  if (s.phase === 'ready' || s.phase === 'execute') {
    n.phase = 'fetch';
    if (s.pc >= TINY_BOXES) return stop(`pc is ${s.pc}, and there is no box ${s.pc}. The program ran off the end of memory: did it need a stop?`);
    n.at = s.pc; n.inst = s.mem[s.pc]; n.pc = s.pc + 1;
    trip({ box: n.at, value: n.inst, to: 'inst' });
    n.say = `<b>Fetch.</b> The CPU copies the number in box ${n.at}: ${n.inst}. pc moves on to ${n.pc}, ready for the next one.`;
    return n;
  }
  const i = s.inst, op = Math.floor(i / 100), box = i % 100, means = tinyMeans(i);
  if (s.phase === 'fetch') {
    n.phase = 'decode';
    if (!means) return stop(`<b>Decode.</b> Box ${s.at} holds ${i}, which isn't an instruction. The CPU doesn't know what to do, and stops.`, s.at);
    const parts = i === 0 ? 'all zeros' : `${op} for ${TINY_OPS[op]}` + (op === 5 ? '' : `, then ${box}, the box`);
    n.say = `<b>Decode.</b> ${i} is ${parts}: <b>${means}</b>${op === 6 ? ', if A is not 0' : ''}.`;
    return n;
  }
  n.phase = 'execute';
  const v = s.mem[box];
  const setA = (value, say) => { n.a = value; n.aChanged = true; n.read = box; trip({ box, value: v, to: 'a' }); n.say = '<b>Execute.</b> ' + say; };
  if (op === 0) return stop('<b>Execute.</b> Stop: the program is finished.');
  if (op === 1) setA(v, `Box ${box} holds ${v}, so now A does too. The box keeps its number.`);
  if (op === 2) { n.mem[box] = s.a; n.changed = box; trip({ box, value: s.a, to: 'a', store: true }); n.say = `<b>Execute.</b> A holds ${s.a}, so now box ${box} does too. What was there before is gone.`; }
  if (op === 3) setA(s.a + v, `A was ${s.a} and box ${box} holds ${v}: A is now ${s.a + v}.`);
  if (op === 4) setA(s.a - v, `A was ${s.a} and box ${box} holds ${v}: A is now ${s.a - v}.`);
  if (op === 5) { n.out.push(s.a); n.say = `<b>Execute.</b> ${s.a} is printed.`; }
  if (op === 6) {
    if (s.a !== 0) { n.pc = box; n.say = `<b>Execute.</b> A is ${s.a}, not 0, so pc becomes ${box}: the program goes on from there.`; }
    else n.say = `<b>Execute.</b> A is 0, so there is no jump. The program goes on with box ${s.pc}.`;
  }
  return n;
}
// One whole instruction.
function tinyInstruction(s) {
  do s = tinyStep(s); while (!s.stopped && s.phase !== 'execute');
  return s;
}
const TINY_LIMIT = 2000;  // instructions; a program still going then is stopped
function tinyRun(mem) {
  let s = tinyStart(mem);
  for (let i = 0; i < TINY_LIMIT && !s.stopped; i++) s = tinyInstruction(s);
  return s;
}

// A Tiny on the page, in `figure`'s .machine. options: mem, phases (Next
// is one phase, not a whole instruction, and arrows show each number
// going to or from memory), edit (the boxes can be typed
// in, and there is a Run button).
function tinyFigure(figure, { mem, phases = false, edit = false }) {
  const root = figure.querySelector('.machine');
  mem = [...mem, ...Array(TINY_BOXES).fill(0)].slice(0, TINY_BOXES);
  root.innerHTML = `<div class="controls"></div>` +
    (phases ? `<div class="phases"><span>fetch</span><span>decode</span><span>execute</span></div>` : '') +
    `<div class="tiny"><div><h4>Memory</h4><div class="boxes"></div></div>
     <div class="cpu"><h4>CPU</h4>
       <div class="cell a"><span class="no">A</span><output></output></div>
       <div class="cell pc"><span class="no">pc (next box)</span><output></output></div>
       ${phases ? '<div class="cell inst"><span class="no">instruction</span><output></output></div>' : ''}
       <h4>Printed</h4><div class="paper"></div>
       ${phases ? '<h4 class="trips"></h4>' : ''}</div>
     ${phases ? '<svg class="trip" aria-hidden="true"></svg>' : ''}</div>
     <div class="say" aria-live="polite"></div>`;
  const find = q => root.querySelector(q);
  const cells = mem.map((v, i) => {
    const cell = document.createElement('div');
    cell.className = 'cell';
    cell.innerHTML = `<span class="no">${i}</span>` + (edit ? `<input inputmode="numeric" aria-label="box ${i}">` : '<output></output>') + '<div class="means"></div>';
    find('.boxes').appendChild(cell);
    if (edit) {
      const input = cell.querySelector('input');
      input.addEventListener('focus', () => input.select());
      input.addEventListener('input', () => {
        const ok = /^-?\d{1,6}$/.test(input.value.trim());
        cell.classList.toggle('wrong', !ok);
        if (!ok) return;
        // A change starts the program again, from the boxes as they were
        // before it ran.
        mem[i] = parseInt(input.value, 10);
        history = [tinyStart(mem)]; f.step = 0; draw(input);
      });
    }
    return cell;
  });
  let history = [tinyStart(mem)];
  const advance = phases ? tinyStep : tinyInstruction;

  function draw(typing = null) {
    const s = history[f.step];
    cells.forEach((cell, i) => {
      const shown = cell.querySelector('input, output');
      if (shown !== typing) shown.value = s.mem[i];
      cell.querySelector('.means').textContent = s.mem[i] >= 100 || (s.mem[i] === 0 && (i === s.pc || i === s.at)) ? tinyMeans(s.mem[i]) : '';
      // while an instruction is under way the outline stays on its box
      const current = phases && s.phase !== 'ready' ? s.at : s.pc;
      cell.className = 'cell' + (i === current && !(s.stopped && !phases) ? ' pc' : '') + (i === s.read ? ' read' : '') +
        (i === s.changed ? ' changed' : '') + (i === s.wrong ? ' wrong' : '');
    });
    find('.a output').value = s.a;
    find('.a').classList.toggle('changed', s.aChanged);
    find('.cpu .pc output').value = s.pc;
    find('.paper').textContent = s.out.join('  ');
    find('.say').innerHTML = s.say;
    if (phases) root.querySelectorAll('.phases span').forEach(p => p.classList.toggle('on', p.textContent === s.phase));
    if (phases) {
      find('.inst output').value = s.inst === null ? '-' : s.inst;
      find('.inst').classList.toggle('changed', s.phase === 'fetch' && s.trip !== null);
      find('.trips').textContent = `Trips to memory: ${s.trips}`;
      drawTrip(s.trip);
    }
    start.disabled = prev.disabled = f.step === 0;
    next.disabled = s.stopped;
    if (run) run.disabled = s.stopped;
  }
  // The number on its way, as an arrow between its box and the CPU.
  function drawTrip(trip) {
    const svg = find('.trip'), area = find('.tiny').getBoundingClientRect();
    if (!trip) { svg.innerHTML = ''; return; }
    const edge = (el, right) => {
      const r = el.getBoundingClientRect();
      // beside each other: from side to side; stacked (a phone): bottom to top
      return stacked ? [r.left + r.width / 2 - area.left, (right ? r.bottom : r.top) - area.top]
                     : [(right ? r.right : r.left) - area.left, r.top + r.height / 2 - area.top];
    };
    const cpu = find('.' + trip.to);
    const stacked = cpu.getBoundingClientRect().top > cells[TINY_BOXES - 1].getBoundingClientRect().bottom;
    let from = edge(cells[trip.box], true), to = edge(cpu, false);
    if (trip.store) [from, to] = [to, from];
    const angle = Math.atan2(to[1] - from[1], to[0] - from[0]);
    const wing = d => `${to[0] - 11 * Math.cos(angle + d)},${to[1] - 11 * Math.sin(angle + d)}`;
    const mid = [(from[0] + to[0]) / 2, (from[1] + to[1]) / 2], w = 16 + 9.5 * String(trip.value).length;
    svg.innerHTML = `<line x1="${from[0]}" y1="${from[1]}" x2="${to[0] - 6 * Math.cos(angle)}" y2="${to[1] - 6 * Math.sin(angle)}"/>` +
      `<polygon points="${to} ${wing(0.45)} ${wing(-0.45)}"/>` +
      `<rect x="${mid[0] - w / 2}" y="${mid[1] - 12}" width="${w}" height="24" rx="12"/><text x="${mid[0]}" y="${mid[1] + 5}">${trip.value}</text>`;
  }
  if (phases) new ResizeObserver(() => drawTrip(history[f.step].trip)).observe(root);

  const f = {
    step: 0,
    go(n) {
      while (n >= history.length && !history[history.length - 1].stopped) history.push(advance(history[history.length - 1]));
      f.step = Math.max(0, Math.min(history.length - 1, n));
      draw();
    },
    mem: () => [...mem],
    load(m) {
      mem = [...m, ...Array(TINY_BOXES).fill(0)].slice(0, TINY_BOXES);
      history = [tinyStart(mem)]; f.step = 0; draw();
    },
  };
  const button = (name, action) => {
    const b = document.createElement('button');
    b.type = 'button'; b.textContent = name;
    b.onclick = () => { activeStepper = f; action(); };
    find('.controls').appendChild(b);
    return b;
  };
  const start = button('Start', () => f.go(0));
  const prev = button('Prev', () => f.go(f.step - 1));
  const next = button('Next', () => f.go(f.step + 1));
  const run = edit ? button('Run', () => {
    f.go(f.step + TINY_LIMIT);
    if (!history[f.step].stopped) find('.say').textContent = `Still running after ${TINY_LIMIT} instructions, so it was paused. It may never stop: is there a jump that is always taken?`;
  }) : null;
  figure.addEventListener('pointerenter', () => { activeStepper = f; });
  if (!activeStepper) activeStepper = f;
  draw();
  return f;
}
