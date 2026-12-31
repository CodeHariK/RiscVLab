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
const RV = {
  addi: ['I', 0], slti: ['I', 2], sltiu: ['I', 3], xori: ['I', 4], ori: ['I', 6], andi: ['I', 7],
  slli: ['S', 1, 0], srli: ['S', 5, 0], srai: ['S', 5, 0x20],
  add: ['R', 0, 0], sub: ['R', 0, 0x20], sll: ['R', 1, 0], slt: ['R', 2, 0], sltu: ['R', 3, 0],
  xor: ['R', 4, 0], srl: ['R', 5, 0], sra: ['R', 5, 0x20], or: ['R', 6, 0], and: ['R', 7, 0],
  lui: ['U'], ebreak: ['E'],
};
const RV_FORM = { I: 'rd, rs1, number', S: 'rd, rs1, places', R: 'rd, rs1, rs2', U: 'rd, number', E: '' };
const RV_EXAMPLE = { I: 'a0, a1, 5', S: 'a0, a1, 3', R: 'a0, a1, a2', U: 'a0, 0x12345', E: '' };

// {words: [{word, text, row}], error, row}
function rvAssemble(source) {
  const words = [], rows = source.split('\n');
  for (const [row, line] of rows.entries()) {
    const text = line.replace(/(#|\/\/).*/, '').trim();
    if (!text) continue;
    const fail = why => ({ words, row, error: `Line ${row + 1}, <code>${text.replace(/&/g, '&amp;').replace(/</g, '&lt;')}</code>: ${why}` });
    const [, op, rest] = text.match(/^(\S+)\s*(.*)$/), known = RV[op.toLowerCase()];
    if (!known) return fail('this chapter has no instruction called that.');
    const [form, funct3, funct7] = known, args = rest ? rest.split(',').map(a => a.trim().toLowerCase()) : [];
    if (args.length !== (RV_FORM[form] ? RV_FORM[form].split(', ').length : 0)) return fail(`it should look like <code>${op} ${RV_EXAMPLE[form]}</code>.`);
    const reg = a => { const i = a === 'fp' ? 8 : NAMES.indexOf(a); return i >= 0 ? i : /^x([12]?\d|3[01])$/.test(a) ? +a.slice(1) : NaN; };
    const num = a => /^-?(\d+|0x[0-9a-f]+)$/.test(a) ? (a[0] === '-' ? -Number(a.slice(1)) : Number(a)) : NaN;
    const regs = args.slice(0, form === 'R' ? 3 : form === 'U' ? 1 : 2).map(reg);
    const badReg = regs.findIndex(r => Number.isNaN(r));
    if (badReg >= 0) return fail(`<code>${args[badReg].replace(/</g, '&lt;')}</code> is not a register.`);
    let word = 0x00100073;
    if (form !== 'E') {
      const [rd, rs1, rs2] = regs, last = args[args.length - 1], n = form === 'R' ? 0 : num(last);
      const [lo, hi] = { I: [-2048, 2047], S: [0, 31], U: [0, 0xfffff], R: [0, 0] }[form];
      if (Number.isNaN(n)) return fail(`<code>${last.replace(/</g, '&lt;')}</code> is not a number.`);
      if (n < lo || n > hi) return fail(`the number can go from ${lo} to ${form === 'U' ? '0xfffff' : hi}.`);
      if (form === 'I') word = n << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | 0x13;
      if (form === 'S') word = funct7 << 25 | n << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | 0x13;
      if (form === 'R') word = funct7 << 25 | rs2 << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | 0x33;
      if (form === 'U') word = n << 12 | rd << 7 | 0x37;
    }
    words.push({ word: word >>> 0, text, row });
  }
  return { words, error: null };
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
function rvRun(words, x = Array(32).fill(0)) {
  for (const { word } of words) { if (word === 0x00100073) break; x = rvStep(word, x); }
  return x;
}
