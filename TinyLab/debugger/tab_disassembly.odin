package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Disassembly tab: the code around pc, a line per instruction:
// address, bits, text. pc's line is highlighted, the instruction the
// last step ran is marked. The program's names (symbols.odin) go on a
// line of their own above the address they start, and after a jump's or
// branch's target, as objdump writes them:
//
//   square:
//     80000008  fe010113  addi sp,sp,-32
//   ...
//     80000058  fb1ff0ef  jal ra,80000008 <square>
//
// A switch at the top picks the text: Real (the instruction itself, as
// the Encoding tab and the trace show it) or Shorthand (the assembler's
// names for common uses: mv, li, ret, j, ...: disasm_short.odin).

// Lines of code shown above the pc's line.
LINES_BEFORE_PC :: 8
LINE_HEIGHT :: 24 // the Code font (18) + its padding and gap
CODE_PANEL_HEADER :: 75 // the code panel's padding and tab buttons
DISASSEMBLY_SWITCH :: 40 // the Real / Shorthand switch

disasm_short: bool // the switch (saved in the settings)

TAB_DISASM_REAL :: "DisasmReal"
TAB_DISASM_SHORT :: "DisasmShort"

// The Real / Shorthand switch. Returns true if it was clicked.
disassembly_input :: proc(session: ^Session) -> bool {
	switch {
	case clicked(TAB_DISASM_REAL):
		disasm_short = false
	case clicked(TAB_DISASM_SHORT):
		disasm_short = true
	case:
		return false
	}
	settings_save(session)
	return true
}

disassembly :: proc(session: ^Session) {
	colors := ui.palette()
	if clay.UI()({layout = {childGap = 8, padding = {bottom = 6}}}) {
		ui.tab(TAB_DISASM_REAL, "Real", !disasm_short)
		ui.tab(TAB_DISASM_SHORT, "Shorthand", disasm_short)
	}
	pc := code_address(m.cpu.pc) // where pc is in the program's code
	rows := 30
	if box, found := panel_box(.Code); found {
		rows = max(5, (int(box.height) - CODE_PANEL_HEADER - DISASSEMBLY_SWITCH) / LINE_HEIGHT)
	}
	if pc != m.cpu.pc {
		// Paging runs this code at another address (a user program).
		note := fmt.tprintf("pc %08x: paging runs the code below from there; it is at %08x", m.cpu.pc, pc)
		if clay.UI()({layout = {padding = {6, 6, 0, 4}}}) {
			clay.TextDynamic(note, ui.text_config(.Code_Small, colors.accent))
		}
		rows -= 1
	}
	// In instructions from code_start: pc's LINES_BEFORE_PC down, the
	// rows filled to the end of the code, then the wheel's scroll.
	code_rows := int(m.code_end - m.code_start) / 4
	last_first := max(0, code_rows - rows)
	start := last_first
	if pc >= m.code_start && pc < m.code_end {
		start = clamp(int(pc - m.code_start) / 4 - LINES_BEFORE_PC, 0, last_first)
	}
	address := m.code_start + u32(4 * scrolled_row(start, 0, last_first))
	symbols := session.symbols[:]
	for row := 0; row < rows && address + 4 <= m.code_end; address += 4 {
		if names := symbols_at(symbols, address); names != "" {
			if clay.UI()({layout = {padding = {6, 6, 2, 2}}}) {
				clay.TextDynamic(fmt.tprintf("%s:", names), ui.text_config(.Code, colors.title))
			}
			row += 1
		}
		disassembly_row(session, address, address == pc, symbols)
		row += 1
	}
}

// One instruction: mark, address, bits, text, and its target's name.
@(private = "file")
disassembly_row :: proc(session: ^Session, address: u32, at_pc: bool, symbols: []Symbol) {
	colors := ui.palette()
	inst, _ := m.ram_read(address, 4)
	buffer: [64]u8
	text := m.disassemble_short(buffer[:], address, inst) if disasm_short else m.disassemble(buffer[:], address, inst)
	mark := "> " if session.has_last && address == session.last_code_pc else "  " // the last step ran it
	target_name := ""
	switch m.opcode(inst) {
	case m.JAL:
		target_name = symbol_offset_text(symbols, address + m.imm_j(inst))
	case m.BRANCH:
		target_name = symbol_offset_text(symbols, address + m.imm_b(inst))
	}
	background := colors.current_line if at_pc else ui.COLOR_NONE
	if clay.UI()({
		layout = {sizing = {width = clay.SizingGrow()}, padding = {6, 6, 2, 2}},
		backgroundColor = background,
		cornerRadius = clay.CornerRadiusAll(4),
	}) {
		clay.TextDynamic(fmt.tprintf("%s  %08x  %08x  %s", mark, address, inst, text), ui.text_config(.Code, colors.text))
		if target_name != "" {
			clay.TextDynamic(fmt.tprintf(" %s", target_name), ui.text_config(.Code, colors.text_dim))
		}
	}
}
