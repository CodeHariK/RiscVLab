"use strict";
// RISC-V for the figures: the registers' names, a small assembler, and a
// machine to run what it makes. The chapters' own code is in code/; this
// only plays along in the page.

const NAMES = ['zero', 'ra', 'sp', 'gp', 'tp', 't0', 't1', 't2', 's0', 's1', 'a0', 'a1', 'a2', 'a3', 'a4', 'a5', 'a6', 'a7',
               's2', 's3', 's4', 's5', 's6', 's7', 's8', 's9', 's10', 's11', 't3', 't4', 't5', 't6'];
const field = (inst, first, count) => (inst >>> first) & (2 ** count - 1);
// 0x and eight characters
const h8 = n => '0x' + hex(n, 8);


// The instructions it knows, each with what tells it apart:
//   I  rd, rs1, number        S  rd, rs1, places (a shift)
//   R  rd, rs1, rs2           U  rd, top 20 bits
//   B  rs1, rs2, label        J  rd, label        L  rd, number(rs1)
const RV = {
  addi: ['I', 0], slti: ['I', 2], sltiu: ['I', 3], xori: ['I', 4], ori: ['I', 6], andi: ['I', 7],
  slli: ['S', 1, 0], srli: ['S', 5, 0], srai: ['S', 5, 0x20],
  add: ['R', 0, 0], sub: ['R', 0, 0x20], sll: ['R', 1, 0], slt: ['R', 2, 0], sltu: ['R', 3, 0],
  xor: ['R', 4, 0], srl: ['R', 5, 0], sra: ['R', 5, 0x20], or: ['R', 6, 0], and: ['R', 7, 0],
  lui: ['U'], ebreak: ['E'],
  beq: ['B', 0], bne: ['B', 1], blt: ['B', 4], bge: ['B', 5], bltu: ['B', 6], bgeu: ['B', 7],
  jal: ['J'], jalr: ['L'], j: ['Jj'], ret: ['Lr'],
};
// Only for pages that ask for jumps (rvAssemble's second argument). j and
// ret are other ways to write a jal and a jalr.
const RV_JUMPS = ['B', 'J', 'L', 'Jj', 'Lr'];
const RV_START = 0x80000000;
const RV_FORM = { I: 'rd, rs1, number', S: 'rd, rs1, places', R: 'rd, rs1, rs2', U: 'rd, number', E: '',
                  B: 'rs1, rs2, label', J: 'rd, label', L: 'rd, number(rs1)', Jj: 'label', Lr: '' };
const RV_EXAMPLE = { I: 'a0, a1, 5', S: 'a0, a1, 3', R: 'a0, a1, a2', U: 'a0, 0x12345', E: '',
                     B: 'a0, a1, loop', J: 'ra, multiply', L: 'zero, 0(ra)', Jj: 'loop', Lr: '' };

// {words: [{word, text, row}], labels, error, row}. With jumps, a line can
// have a label ("loop:") and the instructions above may be used.
function rvAssemble(source, jumps = false) {
  const words = [], labels = {}, rows = source.split('\n'), texts = [];
  let count = 0;
  for (const line of rows) {
    let text = line.replace(/(#|\/\/).*/, '').trim();
    const label = jumps && text.match(/^([a-z_]\w*)\s*:\s*/i);
    if (label) { labels[label[1].toLowerCase()] = count; text = text.slice(label[0].length); }
    texts.push(text);
    if (text) count++;
  }
  for (const [row, text] of texts.entries()) {
    if (!text) continue;
    const fail = why => ({ words, row, error: `Line ${row + 1}, <code>${text.replace(/&/g, '&amp;').replace(/</g, '&lt;')}</code>: ${why}` });
    const [, op, rest] = text.match(/^(\S+)\s*(.*)$/), known = RV[op.toLowerCase()];
    if (!known || (!jumps && RV_JUMPS.includes(known[0]))) return fail('this chapter has no instruction called that.');
    const [form, funct3, funct7] = known, args = rest ? rest.split(',').map(a => a.trim().toLowerCase()) : [];
    if (args.length !== (RV_FORM[form] ? RV_FORM[form].split(', ').length : 0)) return fail(`it should look like <code>${op} ${RV_EXAMPLE[form]}</code>.`);
    const reg = a => { const i = a === 'fp' ? 8 : NAMES.indexOf(a); return i >= 0 ? i : /^x([12]?\d|3[01])$/.test(a) ? +a.slice(1) : NaN; };
    const num = a => /^-?(\d+|0x[0-9a-f]+)$/.test(a) ? (a[0] === '-' ? -Number(a.slice(1)) : Number(a)) : NaN;
    const mem = form === 'L' && args[1].match(/^(-?\w+)\s*\(\s*(\w+)\s*\)$/);
    if (form === 'L' && !mem) return fail(`it should look like <code>jalr ${RV_EXAMPLE.L}</code>.`);
    const regs = (mem ? [args[0], mem[2]] : args.slice(0, { R: 3, U: 1, J: 1, Jj: 0 }[form] ?? 2)).map(reg);
    const badReg = regs.findIndex(r => Number.isNaN(r));
    if (badReg >= 0) return fail(`<code>${(mem && badReg ? mem[2] : args[badReg]).replace(/</g, '&lt;')}</code> is not a register.`);
    let word = 0x00100073;
    if (form === 'Lr') word = 0x00008067;
    else if (['B', 'J', 'Jj'].includes(form)) {
      const label = args[args.length - 1];
      if (!(label in labels)) return fail(`no line is marked <code>${label.replace(/</g, '&lt;')}:</code>.`);
      const d = 4 * (labels[label] - words.length), b = (first, n) => d >> first & (2 ** n - 1);
      word = form === 'B' ? b(12, 1) << 31 | b(5, 6) << 25 | regs[1] << 20 | regs[0] << 15 | funct3 << 12 | b(1, 4) << 8 | b(11, 1) << 7 | 0x63
        : b(20, 1) << 31 | b(1, 10) << 21 | b(11, 1) << 20 | b(12, 8) << 12 | (form === 'J' ? regs[0] : 0) << 7 | 0x6f;
    } else if (form !== 'E') {
      const [rd, rs1, rs2] = regs, last = mem ? mem[1] : args[args.length - 1], n = form === 'R' ? 0 : num(last);
      const [lo, hi] = { I: [-2048, 2047], L: [-2048, 2047], S: [0, 31], U: [0, 0xfffff], R: [0, 0] }[form];
      if (Number.isNaN(n)) return fail(`<code>${last.replace(/</g, '&lt;')}</code> is not a number.`);
      if (n < lo || n > hi) return fail(`the number can go from ${lo} to ${form === 'U' ? '0xfffff' : hi}.`);
      if (form === 'I') word = n << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | 0x13;
      if (form === 'L') word = n << 20 | rs1 << 15 | rd << 7 | 0x67;
      if (form === 'S') word = funct7 << 25 | n << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | 0x13;
      if (form === 'R') word = funct7 << 25 | rs2 << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | 0x33;
      if (form === 'U') word = n << 12 | rd << 7 | 0x37;
    }
    words.push({ word: word >>> 0, text, row });
  }
  return { words, labels, error: null };
}

function rvArithmetic(funct3, other, a, b) {
  const places = b & 31;
  return [other ? a - b : a + b, a << places, (a | 0) < (b | 0) ? 1 : 0, a >>> 0 < b >>> 0 ? 1 : 0,
          a ^ b, other ? (a | 0) >> places : a >>> places, a | b, a & b][funct3] >>> 0;
}
// The registers after one instruction (a new array).
function rvStep(word, x) {
  const n = [...x], rd = field(word, 7, 5), funct3 = field(word, 12, 3), a = x[field(word, 15, 5)], other = field(word, 25, 7) === 0x20;
  const op = field(word, 0, 7);
  if (op === 0x13) n[rd] = rvArithmetic(funct3, other && funct3 === 5, a, word >> 20);
  if (op === 0x33) n[rd] = rvArithmetic(funct3, other, a, x[field(word, 20, 5)]);
  if (op === 0x37) n[rd] = (word & 0xfffff000) >>> 0;
  n[0] = 0;
  return n;
}
// How far a branch or a jal goes.
const rvBranchNumber = w => field(w, 8, 4) << 1 | field(w, 25, 6) << 5 | field(w, 7, 1) << 11 | (w >> 31) << 12;
const rvJumpNumber = w => field(w, 21, 10) << 1 | field(w, 20, 1) << 11 | field(w, 12, 8) << 12 | (w >> 31) << 20;
function rvTaken(word, x) {
  const a = x[field(word, 15, 5)], b = x[field(word, 20, 5)];
  return [a === b, a !== b, false, false, (a | 0) < (b | 0), (a | 0) >= (b | 0), a < b, a >= b][field(word, 12, 3)];
}

// A machine: {x, pc, stopped, why}. rvNext gives the one after one more
// instruction of `words` (as rvAssemble makes them, the first at RV_START).
const rvStart = (x = Array(32).fill(0), first = 0) => ({ x, pc: RV_START + 4 * first, stopped: false, why: '' });
function rvNext(words, s) {
  const at = (s.pc - RV_START) / 4;
  if (s.stopped) return s;
  if (!Number.isInteger(at) || !words[at]) return { ...s, stopped: true, why: `pc is ${h8(s.pc)}, and there is no instruction there. Is an ebreak missing?` };
  const { word } = words[at], op = field(word, 0, 7), rd = field(word, 7, 5);
  if (word === 0x00100073) return { ...s, stopped: true, why: 'ebreak' };
  let { x } = s, pc = s.pc + 4;
  if (op === 0x63) { if (rvTaken(word, x)) pc = s.pc + rvBranchNumber(word); }
  else if (op === 0x6f || op === 0x67) {
    pc = op === 0x6f ? s.pc + rvJumpNumber(word) : x[field(word, 15, 5)] + (word >> 20) & ~1;
    x = [...x]; if (rd) x[rd] = s.pc + 4;
  } else x = rvStep(word, x);
  return { x, pc: pc >>> 0, stopped: false, why: '' };
}
const RV_LIMIT = 100000;  // instructions; a program still going then is stopped
function rvMachine(words, s = rvStart()) {
  for (let i = 0; i < RV_LIMIT && !s.stopped; i++) s = rvNext(words, s);
  return s.stopped ? s : { ...s, why: `It was still running after ${RV_LIMIT} instructions. It may never stop.` };
}
const rvRun = (words, x) => rvMachine(words, rvStart(x)).x;
