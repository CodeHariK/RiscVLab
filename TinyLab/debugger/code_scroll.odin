package tinydbg

import clay "../../emulator/vendor/clay-odin"
import rl "vendor:raylib"
import m "../machine"

// The mouse wheel over the code panel scrolls Source and Disassembly
// away from pc, to read the rest of the program; the next step (pc
// moving) brings them back to pc's line.
//
// code_scroll is how many rows the view is moved down from where pc
// puts it (negative: up). The tabs clamp it to their program, so it
// never runs on past the ends.

code_scroll: f32 // rows; fractions from a trackpad add up
@(private = "file")
scroll_pc: u32 // pc when it was scrolled

CODE_SCROLL_ROWS :: 3 // rows per notch of the wheel

code_scroll_input :: proc() {
	if code_scroll != 0 && m.cpu.pc != scroll_pc {
		code_scroll = 0 // pc moved: back to it
	}
	wheel := rl.GetMouseWheelMove()
	if wheel != 0 && clay.PointerOver(clay.ID(panel_ids[.Code])) {
		code_scroll -= wheel * CODE_SCROLL_ROWS
		scroll_pc = m.cpu.pc
	}
}

// The first row a tab shows: `start` (where pc puts it) moved by the
// scroll, kept in first_row..last_row (code_scroll is clamped with it).
scrolled_row :: proc(start: int, first_row: int, last_row: int) -> int {
	row := clamp(start + int(code_scroll), first_row, max(first_row, last_row))
	code_scroll = f32(row - start) + (code_scroll - f32(int(code_scroll)))
	return row
}
