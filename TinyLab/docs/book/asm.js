"use strict";
// The figure with an assembler: a program to type, its numbers to copy,
// the registers at the end, and tasks. The page has the elements (#tasks,
// #source, #words, ...). A task: name, text, source, and check(words),
// which returns what is wrong, or nothing.
function asmFigure(tasks, jumps = false) {
  const saved = new Map();
  let task = null, made;
  const draw = () => {
    made = rvAssemble(byId('source').value, jumps);
    byId('verdict').textContent = '';
    byId('words').textContent = made.words.map(w => `${h8(w.word)},  // ${w.text}`).join('\n') || ' ';
    const end = rvMachine(made.words);
    byId('regs').innerHTML = made.error ? '' : end.x.map((v, i) => v ? `<tr><td>${NAMES[i]}</td><td>${h8(v)}</td><td>${v | 0}</td></tr>` : '').join('') || '<tr><td>all 0</td></tr>';
    byId('sayAsm').innerHTML = made.error ? `<span class="notyet">${made.error}</span>` : end.why === 'ebreak' ? 'Ready to copy.' : end.why;
  };
  const buttons = tasks.map(t => {
    const b = document.createElement('button');
    b.type = 'button'; b.textContent = t.name; b.onclick = () => choose(t);
    byId('tasks').appendChild(b); return b;
  });
  function choose(t) {
    if (task) saved.set(task, byId('source').value);
    task = t; byId('source').value = saved.get(t) ?? t.source;
    buttons.forEach((b, i) => { const on = tasks[i] === t; b.className = on ? 'on' : ''; b.setAttribute('aria-pressed', on); });
    byId('taskText').textContent = t.text; byId('check').hidden = !t.check; draw();
  }
  byId('source').addEventListener('input', draw);
  byId('check').onclick = () => {
    const wrong = made.error ? 'Fix the line above first.' : task.check(made.words);
    byId('verdict').className = wrong ? 'notyet' : 'good';
    byId('verdict').textContent = wrong || 'It works! Now try it on your own machine.';
  };
  byId('copy').onclick = async () => {
    let done = true;
    try { await navigator.clipboard.writeText(byId('words').textContent); } catch { done = false; getSelection().selectAllChildren(byId('words')); }
    byId('copy').textContent = done ? 'Copied' : 'Selected';
    setTimeout(() => { byId('copy').textContent = 'Copy'; }, 1500);
  };
  choose(tasks[0]);
}
