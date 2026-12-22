package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Memory tab (side panel): a dump of RAM around the interesting
// address, which is, in order:
//
//   1. what the next instruction loads or stores
//   2. what the last step stored
//   3. the last load or store before that (the data in use)
//   4. the stack, if sp points into RAM
//   5. the instruction at pc: code is in memory like any data
//
// A line above the dump says which. Two layouts (the switch at the top):
//   Words: 4 words per row, each a little-endian value, so code reads
//          like the Disassembly tab's hex column
//   Bytes: 8 bytes per row in address order (and as characters), which
//          shows the lowest byte of a value stored first
//
// The bytes the next instruction uses are coloured (load: rs1's colour,
// store: rd's) on the current-line background, as is the instruction at
// pc; what the last step stored has the "changed" background; the last
// load or store before is coloured too. A device register isn't memory:
// it is named on a line of its own, and the dump goes to the next place
// on the list that is RAM. The dump stays inside RAM where it can.
//
// With paging on, the addresses are virtual, as the program sees them
// (view.odin): a line says where each page shown is in physical memory,
// and bytes on a page that isn't mapped show as "--".

MEMORY_ROWS_BEFORE :: 4
MEMORY_ROW_HEIGHT :: 18 // a Code_Small table row

Memory_Layout :: enum {
	Words,
	Bytes,
}

memory_layout: Memory_Layout // saved in the settings

TAB_MEMORY_WORDS :: "MemoryWords"
TAB_MEMORY_BYTES :: "MemoryBytes"

// The Words / Bytes switch. Returns true if it was clicked.
memory_input :: proc(session: ^Session) -> bool {
	switch {
	case clicked(TAB_MEMORY_WORDS):
		memory_layout = .Words
	case clicked(TAB_MEMORY_BYTES):
		memory_layout = .Bytes
	case:
		return false
	}
	settings_save(session)
	return true
}

memory_tab :: proc(session: ^Session) {
	colors := ui.palette()
	if clay.UI()({layout = {childGap = 8, padding = {bottom = 6}}}) {
		ui.tab(TAB_MEMORY_WORDS, "Words", memory_layout == .Words)
		ui.tab(TAB_MEMORY_BYTES, "Bytes", memory_layout == .Bytes)
	}
	next := next_access()
	stored := last_store(session)
	focus, reason, device_note := memory_focus(session, next, stored)
	if device_note != "" {
		wrapped_text(panel_ids[.Side], device_note, ui.text_config(.Code_Small, colors.accent))
	}
	wrapped_text(panel_ids[.Side], reason, ui.text_config(.Code_Small, colors.text_dim))

	rows := 16
	if box, found := panel_box(.Side); found {
		rows = max(4, (int(box.height) - 170) / MEMORY_ROW_HEIGHT)
	}
	if m.paging_on() {
		rows = max(4, rows - 2) // room for the page lines
	}
	row_bytes := u32(16) if memory_layout == .Words else 8
	cell_size := u32(4) if memory_layout == .Words else 1
	first := first_row(focus, row_bytes, u32(rows))
	if m.paging_on() {
		page_lines(first, first + u32(rows) * row_bytes)
	}
	table := make([dynamic]ui.Table_Row, 0, rows, context.temp_allocator)
	for row in 0 ..< rows {
		address := first + u32(row) * row_bytes
		cells := make([dynamic]ui.Table_Cell, 0, 10, context.temp_allocator)
		append(&cells, ui.Table_Cell{text = fmt.tprintf("%08x", address), color = colors.text_dim})
		for column in 0 ..< row_bytes / cell_size {
			append(&cells, memory_cell(address + column * cell_size, cell_size, next, stored, session.recent_access))
		}
		if memory_layout == .Bytes {
			append(&cells, ui.Table_Cell{text = row_characters(address, row_bytes), color = colors.text_dim})
		}
		append(&table, ui.Table_Row{cells = cells[:]})
	}
	ui.table(clay.ID("MemoryTable"), table[:])
}

// What the last step stored, if it did.
@(private = "file")
last_store :: proc(session: ^Session) -> Access {
	if !session.has_last || session.last.store_size == 0 {
		return {}
	}
	return {.Store, session.last.store_addr, session.last.store_size}
}

// The first row shown: MEMORY_ROWS_BEFORE rows above the focus's, moved
// so that the rows stay in RAM when the focus is in RAM (the stack is
// at its very top).
@(private = "file")
first_row :: proc(focus: u32, row_bytes: u32, rows: u32) -> u32 {
	first := focus - focus % row_bytes
	if m.paging_on() || !m.in_ram(focus, 1) { // (virtual addresses: no RAM ends to keep to)
		return first - min(first, MEMORY_ROWS_BEFORE * row_bytes)
	}
	ram_end := m.RAM_BASE + u32(len(m.ram))
	first = first - min(first - m.RAM_BASE, MEMORY_ROWS_BEFORE * row_bytes)
	if first + rows * row_bytes > ram_end {
		first = max(m.RAM_BASE, ram_end - rows * row_bytes)
	}
	return first
}

// Where to centre the dump and a line saying why: the first place on
// the list (at the top) that is in RAM. A device register met on the
// way is named in `device_note`.
@(private = "file")
memory_focus :: proc(session: ^Session, next: Access, stored: Access) -> (address: u32, reason: string, device_note: string) {
	recent := session.recent_access
	candidates := [?]struct {
		access: Access,
		reason: string,
	} {
		{next, fmt.tprintf("the next instruction %s", access_text(next, "loads", "stores"))},
		{stored, fmt.tprintf("the last step stored %s at %08x", bytes_text(stored.size), stored.address)},
		{recent, fmt.tprintf("the last load or store: %s", access_text(recent, "loaded", "stored"))},
	}
	for candidate in candidates {
		access := candidate.access
		if access.kind == .None {
			continue
		}
		if view_in_ram(access.address, 1) {
			return access.address, candidate.reason, device_note
		}
		physical, _ := view_physical(access.address)
		if name := device_register_name(physical); name != "" && device_note == "" {
			device_note = fmt.tprintf("%s: %08x is a device register, %s, not memory (see the Devices tab)", candidate.reason, access.address, name)
		}
	}
	if view_in_ram(m.cpu.x[2], 1) {
		return m.cpu.x[2], fmt.tprintf("around the stack: sp = %08x", m.cpu.x[2]), device_note
	}
	return m.cpu.pc, "the instruction at pc: code is in memory like any data", device_note
}

// "loads 4 bytes from 81fffff0" / "stores 1 byte at f0002000".
@(private = "file")
access_text :: proc(access: Access, load: string, store: string) -> string {
	if access.kind == .Load {
		return fmt.tprintf("%s %s from %08x", load, bytes_text(access.size), access.address)
	}
	return fmt.tprintf("%s %s at %08x", store, bytes_text(access.size), access.address)
}

@(private = "file")
bytes_text :: proc(size: u32) -> string {
	return "1 byte" if size == 1 else fmt.tprintf("%d bytes", size)
}

// One word or byte in hex ("--" outside RAM), coloured if the next
// access, the last store, the last load or store before, or the
// instruction at pc uses it.
@(private = "file")
memory_cell :: proc(address: u32, size: u32, next: Access, stored: Access, recent: Access) -> ui.Table_Cell {
	colors := ui.palette()
	cell := ui.Table_Cell{text = "--------" if size == 4 else "--"}
	if value, ok := view_read(address, size); ok {
		cell.text = fmt.tprintf("%08x", value) if size == 4 else fmt.tprintf("%02x", value)
	}
	if access_overlaps(recent, address, size) {
		cell.color = field_color(Field_Kind.Rs1 if recent.kind == .Load else Field_Kind.Rd)
	}
	if access_overlaps({.Load, m.cpu.pc, 4}, address, size) {
		cell.background = colors.current_line
	}
	if access_overlaps(next, address, size) {
		cell.color = field_color(Field_Kind.Rs1 if next.kind == .Load else Field_Kind.Rd)
		cell.background = colors.current_line
	}
	if access_overlaps(stored, address, size) {
		cell.background = colors.changed
	}
	return cell
}

// A row's bytes as characters, "." for the ones that aren't printable.
@(private = "file")
row_characters :: proc(address: u32, count: u32) -> string {
	text := make([]u8, count, context.temp_allocator)
	for i in 0 ..< count {
		c, ok := view_read(address + i, 1)
		text[i] = u8(c) if ok && c >= ' ' && c <= '~' else '.'
	}
	return string(text)
}

// With paging on: a line per page the dump shows, "virtual 00401000..
// is physical 80109000.." (or not mapped).
@(private = "file")
page_lines :: proc(first: u32, end: u32) {
	colors := ui.palette()
	page := first &~ (m.PAGE_SIZE - 1)
	for {
		text := fmt.tprintf("virtual %08x.. is not mapped", page)
		if pa, ok := view_physical(page); ok {
			text = fmt.tprintf("virtual %08x.. is physical %08x..", page, pa)
		}
		wrapped_text(panel_ids[.Side], text, ui.text_config(.Code_Small, colors.accent))
		next := page + m.PAGE_SIZE
		if next >= end || next < page {
			break
		}
		page = next
	}
}
