package tinydbg

import "core:fmt"
import "core:strings"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Source tab (in the code panel, beside Disassembly): the program's source file
// (source.odin) around the line pc is on, the way the Disassembly tab
// shows the code: that line highlighted, the line the last step ran
// marked, comments dimmer.
//
//      19    la    t0, handler
//   >  20    csrw  stvec, t0
//      21    li    s1, 0x11      # values the handler overwrites, ...

SOURCE_LINE_HEIGHT :: 21 // the Code_Small font (16) and the row's padding
SOURCE_LINES_BEFORE :: 8 // lines shown above pc's

source_tab :: proc(session: ^Session) {
	colors := ui.palette()
	if !session.has_source {
		clay.TextDynamic("No source for this program: no .lines file next to it (the tests get one from make).", ui.text_config(.Text, colors.text_dim))
		return
	}
	source := &session.source
	current, known := source_line_at(source, m.cpu.pc, m.code_end)
	if !known {
		message := fmt.tprintf("pc %08x has no source line (it is outside the program's code): see the Disassembly tab", m.cpu.pc)
		clay.TextDynamic(message, ui.text_config(.Text, colors.text_dim))
		return
	}
	last := -1
	if session.has_last {
		last, _ = source_line_at(source, session.last_pc, m.code_end)
	}

	rows := 30
	if box, found := panel_box(.Code); found {
		rows = max(5, int(box.height) / SOURCE_LINE_HEIGHT - 3)
	}
	first := max(1, min(current - SOURCE_LINES_BEFORE, len(source.lines) - rows + 1))
	for number in first ..< min(first + rows, len(source.lines) + 1) {
		source_row(source.lines[number - 1], number, number == current, number == last)
	}
}

// One line: its number, the code, the comment (from "#") dimmer.
@(private = "file")
source_row :: proc(text: string, number: int, current: bool, ran_last: bool) {
	colors := ui.palette()
	code, comment := text, ""
	if hash := strings.index_byte(text, '#'); hash >= 0 {
		code, comment = text[:hash], text[hash:]
	}
	mark := "> " if ran_last else "  "
	background := colors.current_line if current else ui.COLOR_NONE
	if clay.UI()({
		layout = {sizing = {width = clay.SizingGrow()}, padding = {6, 6, 1, 1}},
		backgroundColor = background,
		cornerRadius = clay.CornerRadiusAll(4),
	}) {
		digits := fmt.tprintf("%d", number)
		SPACES := "    "
		padding := SPACES[:max(0, 4 - len(digits))] // right-aligned, in 4 columns
		clay.TextDynamic(fmt.tprintf("%s%s%s  ", mark, padding, digits), ui.text_config(.Code_Small, colors.text_dim))
		clay.TextDynamic(code, ui.text_config(.Code_Small, colors.text))
		clay.TextDynamic(comment, ui.text_config(.Code_Small, colors.text_dim))
	}
}
