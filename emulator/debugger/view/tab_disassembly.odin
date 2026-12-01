package view

import "core:fmt"
import clay "../../vendor/clay-odin"
import rv "../../core"
import disasm "../../disasm"
import ui "../ui"
import state "../state"

// The Disassembly tab: the instructions decoded from memory, with labels.

// Disassembly of the instructions around the PC, current one highlighted.
// Instructions are 2 or 4 bytes (the C extension), so the listing goes by
// session.code_starts, where each one begins, rather than counting in 4s.
@(private)
tab_disassembly :: proc(session: ^state.Session) {
	colors := ui.palette()
	lines := visible_lines(CODE_LINE_HEIGHT)
	// The listing is by physical address: with paging on, find the pc's
	// line through the page table, and say so on a line of its own.
	pc, _ := state.pc_physical(session)
	if note := state.pc_note(session); note != "" {
		clay.TextDynamic(note, ui.text_config(.Text, colors.text_dim))
		lines -= 1
	}
	code_start, end := state.session_code_range(session)
	total := len(session.code_starts)
	first := 0
	pc_index := -1
	if pc >= code_start && pc < end {
		index, found := state.code_start_index(session, pc)
		if !found {
			// Data in the code put the walk out of step with the pc:
			// walk again, making the pc one of the starts.
			state.code_starts_build(session, pc)
			total = len(session.code_starts)
			index, found = state.code_start_index(session, pc)
		}
		pc_index = index
		first = first_visible_index(pc_index, lines, total)
		// first_visible_index counts instructions, but labels take lines
		// too: start later until the pc's line is back above the bottom
		// third. (Not while scrolled with the wheel: then the pc may be
		// out of view on purpose.)
		if display.code_scroll == 0 {
			keep_below := lines / 3
			for first < pc_index && disassembly_lines(session, first, pc_index) > lines - keep_below {
				first += 1
			}
		}
	}

	// Symbol labels (e.g. "test_2:") take a line of their own, so count
	// lines drawn rather than instructions.
	buffer: [disasm.BUFFER_SIZE]u8
	drawn := 0
	display.code_line_addresses = {}
	for index := first; index < total && drawn < lines && index - first < CODE_LINES_MAX; index += 1 {
		address := session.code_starts[index]
		line := index - first
		if label := state.symbol_names_at(session, address); label != "" {
			if clay.UI(clay.ID("CodeLabel", u32(line)))({layout = {padding = {6, 6, 4, 0}}}) {
				clay.TextDynamic(fmt.tprintf("%s:", label), ui.text_config(.Code, colors.title))
			}
			drawn += 1
		}
		drawn += 1
		raw, _ := rv.machine_peek(&session.machine, address, 4)
		instruction := u32(raw)
		// A compressed instruction: its 2 bytes, padded so the text lines up.
		bits := fmt.tprintf("%04x    ", instruction & 0xFFFF) if rv.instruction_size(instruction) == 2 else fmt.tprintf("%08x", instruction)
		current := index == pc_index
		// ">" the next instruction, "*" a breakpoint (click a line to set
		// or clear one; Run stops there).
		breakpoint := state.session_has_breakpoint(session, address)
		text := fmt.tprintf(
			"%s%s%08x  %s  %s",
			">" if current else " ",
			"*" if breakpoint else " ",
			address,
			bits,
			disasm.disassemble(buffer[:], address, instruction),
		)
		highlight := colors.current_line if current else ui.COLOR_NONE
		if breakpoint && !current {
			highlight = colors.unreachable // the light red of a stop
		}
		display.code_line_addresses[line] = address
		if clay.UI(clay.ID(CODE_LINE_ID, u32(line)))({
			layout = {sizing = {width = clay.SizingGrow()}, padding = {6, 6, 2, 2}},
			backgroundColor = highlight,
			cornerRadius = clay.CornerRadiusAll(3),
		}) {
			clay.TextDynamic(text, ui.text_config(.Code, colors.text))
		}
	}
}

// Lines the listing takes from instruction `first` up to and including
// instruction `last` (indices into session.code_starts): one per
// instruction, one per label line.
@(private)
disassembly_lines :: proc(session: ^state.Session, first: int, last: int) -> int {
	count := 0
	for index in first ..= last {
		count += 1
		if state.symbol_names_at(session, session.code_starts[index]) != "" {
			count += 1
		}
	}
	return count
}
