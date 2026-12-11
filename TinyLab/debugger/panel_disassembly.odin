package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Disassembly panel.

// Lines of code shown above the pc's line.
LINES_BEFORE_PC :: 8
LINE_HEIGHT :: 24 // the Code font (18) + its padding and gap

// The code around pc, a line per instruction: address, bits, text. The
// pc's line is highlighted; the instruction the last step ran is marked.
disassembly :: proc(session: ^Session) {
	colors := ui.palette()
	pc := m.cpu.pc
	lines := 30
	if area := clay.GetElementData(clay.ID("DisassemblyPanel")); area.found {
		lines = max(5, int(area.boundingBox.height) / LINE_HEIGHT - 2)
	}
	first := m.code_start
	if pc >= m.code_start && pc < m.code_end && pc - m.code_start > 4 * LINES_BEFORE_PC {
		first = pc - 4 * LINES_BEFORE_PC
	}
	buffer: [64]u8
	for i in 0 ..< lines {
		address := first + u32(4 * i)
		if address + 4 > m.code_end {
			break
		}
		inst, _ := m.ram_read(address, 4)
		mark := "  "
		if session.has_last && address == session.last_pc {
			mark = "> " // the instruction the last step ran
		}
		text := fmt.tprintf("%s%08x  %08x  %s", mark, address, inst, m.disassemble(buffer[:], address, inst))
		background := colors.current_line if address == pc else ui.COLOR_NONE
		if clay.UI()({layout = {sizing = {width = clay.SizingGrow()}, padding = {6, 6, 2, 2}}, backgroundColor = background, cornerRadius = clay.CornerRadiusAll(4)}) {
			clay.TextDynamic(text, ui.text_config(.Code, colors.text))
		}
	}
}
