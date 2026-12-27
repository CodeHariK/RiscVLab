"use strict";
// Chapter 1's three made-up machines, which differ in where an
// instruction finds its numbers:
//
//   one     one register, A:      load x / add x / store x
//   stack   a pile of numbers:    push x / add / pop x
//   regs    registers r1 .. r6:   load r1, x / add r3, r1, r2 / store r3, x
//
// Programs are text, a line per instruction. Memory boxes have names (a,
// total) or numbers; regs can also use a register as the address,
// load r1, [r2]. "name:" marks a line to jump to; # starts a comment.

// What each instruction is written with: R a register, M a box, N a
// number, L a label.
const MACHINE_OPS = {
  one:   { load: 'M', store: 'M', add: 'M', sub: 'M', mul: 'M', jump: 'L', print: '', stop: '' },
  stack: { push: 'M', pop: 'M', add: '', sub: '', mul: '', print: '', stop: '' },
  regs:  { load: 'RM', store: 'RM', set: 'RN', add: 'RRR', sub: 'RRR', mul: 'RRR', jump: 'RL', print: 'R', stop: '' },
};
const EXAMPLES = { load: 'load r1, a', store: 'store r1, a', set: 'set r1, 5', add: 'add r3, r1, r2', sub: 'sub r3, r1, r2',
                   mul: 'mul r3, r1, r2', jump: 'jump r1, loop', print: 'print r1', stop: 'stop' };
const MATH = { add: ['+', (x, y) => x + y], sub: ['-', (x, y) => x - y], mul: ['*', (x, y) => x * y] };

// The program's instructions, {op, args, row}; error says what is wrong.
function assemble(kind, source, mem) {
  const code = [], labels = {}, rows = source.split('\n');
  const fail = (row, why) => ({ code: [], error: `Line ${row + 1}, <code>${rows[row].trim().replace(/[&<]/g, c => c === '&' ? '&amp;' : '&lt;')}</code>: ${why}`, row });
  for (const [row, line] of rows.entries()) {
    let s = line.replace(/#.*/, '').trim();
    const label = s.match(/^([a-z]\w*):\s*/i);
    if (label) { labels[label[1]] = code.length; s = s.slice(label[0].length); }
    if (!s) continue;
    const [op, ...rest] = s.split(/\s+/);
    const args = rest.join('').split(',').filter(x => x);
    const shape = MACHINE_OPS[kind][op];
    if (shape === undefined) return fail(row, `there is no instruction called that. There are: ${Object.keys(MACHINE_OPS[kind]).join(', ')}.`);
    if (args.length !== shape.length) return fail(row, `it should look like <code>${EXAMPLES[op]}</code>.`);
    code.push({ op, args, row });
  }
  for (const { op, args, row } of code) {
    const shape = MACHINE_OPS[kind][op];
    for (const [i, arg] of args.entries()) {
      if (shape[i] === 'R' && !/^r[1-6]$/.test(arg)) return fail(row, `the registers are r1 to r6.`);
      if (shape[i] === 'N' && !/^-?\d+$/.test(arg)) return fail(row, `set needs a number.`);
      if (shape[i] === 'L' && !(arg in labels)) return fail(row, `no line is marked <code>${arg}:</code>.`);
      if (shape[i] === 'M' && !(arg in mem) && !(kind === 'regs' && /^\[r[1-6]\]$/.test(arg))) return fail(row, `there is no box called that.`);
    }
  }
  return { code, labels, error: null };
}

const machineStart = (kind, mem) => ({
  regs: kind === 'one' ? { A: 0 } : kind === 'regs' ? { r1: 0, r2: 0, r3: 0, r4: 0, r5: 0, r6: 0 } : {},
  stack: [], mem: { ...mem }, out: [], pc: 0, ran: -1, instructions: 0, numbers: 0,
  read: null, changed: null, stopped: false, failed: false, say: 'Nothing has run yet.' });

// The machine after one more instruction.
function machineStep(kind, program, s) {
  if (s.stopped) return s;
  const n = { ...s, regs: { ...s.regs }, stack: [...s.stack], mem: { ...s.mem }, out: [...s.out], read: null, changed: null };
  const stop = (say, failed = false) => { n.stopped = true; n.failed = failed; n.say = say; return n; };
  if (s.pc >= program.code.length) return stop('The program is finished.');
  const { op, args } = program.code[s.pc];
  n.ran = s.pc; n.pc = s.pc + 1; n.instructions++;
  // the box an argument names, a register's number if it is [r2]
  const boxOf = arg => arg[0] === '[' ? String(s.regs[arg.slice(1, -1)]) : arg;
  const missing = box => stop(`There is no box ${box}, so the machine stops.`, true);
  const readBox = box => { n.numbers++; n.read = box; return s.mem[box]; };
  const writeBox = (box, v) => { n.numbers++; n.mem[box] = v; n.changed = box; };
  const setReg = (r, v) => { n.regs[r] = v; n.changed = r; };

  if (op === 'stop') return stop('Stop: the program is finished.');
  if (op === 'print') {
    const v = kind === 'one' ? s.regs.A : kind === 'stack' ? n.stack.pop() : s.regs[args[0]];
    if (v === undefined) return stop('The pile is empty.', true);
    n.out.push(v); n.say = `${v} is printed.`;
  } else if (op === 'jump') {
    const r = kind === 'one' ? 'A' : args[0], to = args[args.length - 1];
    if (s.regs[r] !== 0) { n.pc = program.labels[to]; n.say = `${r} is ${s.regs[r]}, not 0: back to <b>${to}</b>.`; }
    else n.say = `${r} is 0: no jump.`;
  } else if (op === 'set') {
    setReg(args[0], parseInt(args[1], 10)); n.say = `${args[1]} goes into ${args[0]}. The number was in the instruction, so there is no extra trip.`;
  } else if (kind === 'stack') {
    if (op === 'push') { const v = readBox(args[0]); n.stack.push(v); n.changed = 'top'; n.say = `${args[0]} is ${v}: put it on the pile.`; }
    else if (op === 'pop') {
      if (!n.stack.length) return stop('The pile is empty.', true);
      const v = n.stack.pop(); writeBox(args[0], v); n.say = `Take ${v} off the pile and store it in ${args[0]}.`;
    } else {
      if (n.stack.length < 2) return stop('There aren\'t two numbers on the pile.', true);
      const y = n.stack.pop(), x = n.stack.pop(), v = MATH[op][1](x, y);
      n.stack.push(v); n.changed = 'top'; n.say = `Take ${y} and ${x} off, put ${x} ${MATH[op][0]} ${y} = ${v} on.`;
    }
  } else if (kind === 'one') {
    if (op === 'store') { writeBox(args[0], s.regs.A); n.say = `A holds ${s.regs.A}: store it in ${args[0]}.`; }
    else {
      const v = readBox(args[0]);
      if (op === 'load') { setReg('A', v); n.say = `${args[0]} is ${v}: load it into A.`; }
      else { const w = MATH[op][1](s.regs.A, v); setReg('A', w); n.say = `A becomes ${s.regs.A} ${MATH[op][0]} ${v} = ${w}.`; }
    }
  } else if (op === 'load' || op === 'store') {
    const box = boxOf(args[1]), where = args[1][0] === '[' ? `${args[1].slice(1, -1)} holds ${box}, so this is box ${box}. ` : '';
    if (!(box in s.mem)) return missing(box);
    if (op === 'load') { const v = readBox(box); setReg(args[0], v); n.say = `${where}${v} goes into ${args[0]}.`; }
    else { writeBox(box, s.regs[args[0]]); n.say = `${where}${args[0]} holds ${s.regs[args[0]]}: store it in ${box}.`; }
  } else {
    const x = s.regs[args[1]], y = s.regs[args[2]], v = MATH[op][1](x, y);
    setReg(args[0], v); n.say = `${args[1]} ${MATH[op][0]} ${args[2]} is ${x} ${MATH[op][0]} ${y} = ${v}: into ${args[0]}. No trip to memory for the numbers.`;
  }
  if (n.pc >= program.code.length && !n.stopped) n.stopped = true;
  return n;
}
const MACHINE_LIMIT = 2000;
function machineRun(kind, source, mem) {
  const program = assemble(kind, source, mem);
  if (program.error) return { ...machineStart(kind, mem), error: program.error };
  let s = machineStart(kind, mem);
  for (let i = 0; i < MACHINE_LIMIT && !s.stopped; i++) s = machineStep(kind, program, s);
  return s;
}
const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;
const tripsText = s => `${plural(s.instructions, 'instruction')} + ${plural(s.numbers, 'number')} = ${plural(s.instructions + s.numbers, 'trip')} to memory`;

// A machine on the page, in `root`. options: kind, source, mem, regs
// (which registers to show), edit (the program can be typed), run (a Run
// button).
function machineFigure(root, { kind, source, mem, regs = null, edit = false, run = edit }) {
  root.innerHTML = `<div class="controls"></div><div class="m-parts">
      <div class="m-code">${edit ? '<textarea spellcheck="false" autocapitalize="off" aria-label="your program"></textarea>' : '<ol></ol>'}</div>
      <div class="m-state"><div class="m-cpu"></div><h4>Memory</h4><div class="m-row m-mem"></div>
        <div${edit || /\bprint\b/.test(source) ? '' : ' hidden'}><h4>Printed</h4><div class="paper"></div></div></div></div>
    <p class="m-trips"></p><div class="say" aria-live="polite"></div>`;
  const find = q => root.querySelector(q), area = find('textarea');
  let program, history;
  const reset = () => { program = assemble(kind, source, mem); history = [machineStart(kind, mem)]; f.step = 0; };

  const cell = (name, value, cls) => `<div class="cell m-cell ${cls}"><span class="no">${name}</span><output>${value}</output></div>`;
  function draw() {
    const s = history[f.step];
    const row = s.stopped && !s.failed ? -1 : (program.code[s.failed ? s.ran : s.pc] || { row: -1 }).row;
    if (area) {
      const bad = program.error ? program.row : row;
      area.style.setProperty('--line', bad);
      area.style.setProperty('--mark', bad < 0 ? 'transparent' : program.error || s.failed ? '#fdeaea' : '#dce9fc');
    } else {
      const ran = f.step > 0 && s.ran >= 0 ? program.code[s.ran].row : -1;
      find('ol').innerHTML = source.split('\n').map((l, i) =>
        `<li class="${i === row ? 'pc' : ''}${i === ran ? ' ran' : ''}">${l.replace(/#.*/, '<i>$&</i>') || '&nbsp;'}</li>`).join('');
    }
    const cls = name => name === s.changed ? 'changed' : name === s.read ? 'read' : '';
    find('.m-cpu').innerHTML = kind === 'stack'
      ? `<h4>The pile</h4><div class="m-pile">${s.stack.map((v, i) => `<div class="${i === s.stack.length - 1 && s.changed === 'top' ? 'changed' : ''}">${v}</div>`).join('')}</div>`
      : `<h4>${kind === 'one' ? 'Register' : 'Registers'}</h4><div class="m-row">${(regs || Object.keys(s.regs)).map(r => cell(r, s.regs[r], cls(r))).join('')}</div>`;
    find('.m-mem').innerHTML = Object.keys(s.mem).map(k => cell(k, s.mem[k], cls(k))).join('');
    find('.paper').textContent = s.out.join('  ');
    find('.m-trips').textContent = tripsText(s);
    find('.say').innerHTML = program.error || s.say;
    start.disabled = prev.disabled = f.step === 0;
    next.disabled = s.stopped || !!program.error;
    if (runButton) runButton.disabled = next.disabled;
  }
  const f = {
    step: 0,
    go(n) {
      if (program.error) return;
      while (n >= history.length && !history[history.length - 1].stopped) history.push(machineStep(kind, program, history[history.length - 1]));
      f.step = Math.max(0, Math.min(history.length - 1, n));
      draw();
    },
    source: () => source,
    load(newSource, newMem) { source = newSource; mem = newMem; if (area) area.value = source; reset(); draw(); },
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
  const runButton = run ? button('Run', () => {
    f.go(f.step + MACHINE_LIMIT);
    if (!history[f.step].stopped) find('.say').textContent = `Still running after ${MACHINE_LIMIT} instructions, so it was paused. Is there a jump that is always taken?`;
  }) : null;
  if (area) {
    area.value = source;
    area.addEventListener('input', () => { source = area.value; reset(); draw(); });
  }
  root.addEventListener('pointerenter', () => { activeStepper = f; });
  if (!activeStepper) activeStepper = f;
  reset(); draw();
  return f;
}
