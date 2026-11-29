package view

import "core:fmt"
import clay "../../vendor/clay-odin"
import rv "../../core"
import devices "../../devices"
import ui "../ui"
import state "../state"

// The Memory tab: a dump of memory around the interesting address, which
// is (in order of preference):
//
//   1. the address the next instruction loads from or stores to
//   2. the memory the last step changed
//   3. the last load or store (so the view stays on the data in use)
//   4. the program's data (.data / .bss), if it has any
//   5. the stack pointer, if it points into RAM
//   6. the instruction at the PC: instructions live in the same memory as data
//
// Symbol names (labels and variables from the ELF) are shown on a line
// above the row they fall in.
//
// RAM only. When the interesting address is a device register (a load
// or store to the UART or the CLINT), the tab names the register and its
// value instead of a dump, and points to the Devices tab: a device's
// registers aren't memory (some values are worked out on each read, and
// grouping four 1-byte registers into a word means nothing). Addresses
// outside RAM show as "--".
//
// Two layouts (switch at the top of the tab):
//   Words: 4 x 32-bit words per row, each read as a little-endian value,
//          so code reads exactly like the Disassembly tab's hex column.
//   Bytes: 8 bytes per row in address order, which shows that RISC-V
//          stores the lowest byte of a value first (little-endian).
//
// The word (or bytes) the next instruction will load or store, and the
// instruction at the PC itself, get the current-line background used in
// the code views; the accessed bytes are also coloured (load: rs1 colour,
// store: rd colour). What the last step changed has the "changed"
// background.

MEMORY_ROWS :: 24
MEMORY_ROWS_BEFORE :: 4
WORDS_PER_ROW :: 4

tab_memory :: proc(session: ^state.Session) {
	colors := ui.palette()
	if clay.UI(clay.ID("MemoryLayoutTabs"))({layout = {childGap = 8, padding = {bottom = 6}}}) {
		ui.tab(TAB_ID_MEMORY_WORDS, "Words", display.memory_layout == .Words)
		ui.tab(TAB_ID_MEMORY_BYTES, "Bytes", display.memory_layout == .Bytes)
	}

	access := state.next_memory_access(session)
	changed: state.Memory_Access
	if record, has_record := session.last_step.?; has_record && record.memory_changed {
		changed = {.Store, record.memory_address, record.memory_size, 0}
	}
	focus, reason := memory_focus(session, access, changed)
	wrapped_text(reason, ui.text_config(.Code_Small, colors.text_dim))
	if device, _, is_device := rv.bus_device_at(&session.machine.bus, focus); is_device {
		device_register_note(session, device, focus, access)
		return
	}

	row_bytes := u64(WORDS_PER_ROW * 4) if display.memory_layout == .Words else 8
	cell_size: u64 = 4 if display.memory_layout == .Words else 1
	first := first_row_address(focus, row_bytes)
	rows := make([dynamic]ui.Table_Row, 0, 2 * MEMORY_ROWS, context.temp_allocator)
	for row in 0 ..< MEMORY_ROWS {
		row_address := first + u64(row) * row_bytes
		if names := state.symbol_names_in(session, row_address, row_address + row_bytes, true); names != "" {
			append(&rows, ui.Table_Row{cells = ui.cells({text = names}), color = colors.accent, span = true})
		}
		cells := make([]ui.Table_Cell, 1 + row_bytes / cell_size, context.temp_allocator)
		cells[0] = {text = fmt.tprintf("%08x", row_address), color = colors.text_dim}
		for column in 0 ..< row_bytes / cell_size {
			cells[1 + column] = memory_cell(session, row_address + column * cell_size, cell_size, access, changed)
		}
		append(&rows, ui.Table_Row{cells = cells})
	}
	ui.table(clay.ID("MemoryTable"), rows[:], tab_table())
}

// A few rows before the focus, but never starting below RAM when the
// focus is in RAM (there is nothing there to show).
@(private)
first_row_address :: proc(focus: u64, row_bytes: u64) -> u64 {
	aligned := focus - focus % row_bytes
	before := MEMORY_ROWS_BEFORE * row_bytes
	if aligned < before {
		return 0
	}
	first := aligned - before
	if focus >= rv.RAM_BASE && first < rv.RAM_BASE {
		first = rv.RAM_BASE
	}
	return first
}

// Where to centre the dump, and a line saying why.
@(private)
memory_focus :: proc(session: ^state.Session, access: state.Memory_Access, changed: state.Memory_Access) -> (address: u64, reason: string) {
	if access.kind != .None {
		place := fmt.tprintf("0x%x", access.address)
		if access.virtual != 0 {
			place = fmt.tprintf("0x%x (virtual; physical 0x%x)", access.virtual, access.address)
		}
		if access.kind == .Load {
			return access.address, fmt.tprintf("next instruction loads %s from %s", bytes_text(access.size), place)
		}
		return access.address, fmt.tprintf("next instruction stores %s to %s", bytes_text(access.size), place)
	}
	if changed.kind != .None {
		return changed.address, fmt.tprintf("last step wrote %s at 0x%x", bytes_text(changed.size), changed.address)
	}
	if last := session.last_access; last.kind != .None {
		verb := "loaded" if last.kind == .Load else "stored"
		return last.address, fmt.tprintf("last memory access: %s %s at 0x%x", verb, bytes_text(last.size), last.address)
	}
	program := session.program
	if program.data_end > program.data_start {
		return program.data_start, fmt.tprintf(
			"the program's data (.data / .bss): 0x%x - 0x%x",
			program.data_start,
			program.data_end,
		)
	}
	sp := rv.reg_read(&session.machine.cpu, 2)
	if _, in_ram := rv.machine_peek(&session.machine, sp, 1); in_ram {
		return sp, fmt.tprintf("around the stack pointer sp = 0x%x", sp)
	}
	pc, _ := state.pc_physical(session) // where the instruction really is, with paging on
	return pc, "the instruction at pc: instructions are stored in memory like any data"
}

// In place of a dump, when the focus is a device register: which
// register, its value, and where to look.
//
//   0x10000001 is a device register, not memory:
//     uart IER = 0x00
//   The Devices tab shows every register of the device, with what its
//   value means; the one the next instruction uses is coloured there.
@(private)
device_register_note :: proc(session: ^state.Session, device: ^rv.Device, address: u64, access: state.Memory_Access) {
	colors := ui.palette()
	writing := access.kind == .Store && access.address == address
	size := access.size if access.kind != .None && access.address == address else 1
	name := state.device_register_name(session, address) // clint.mtime, uart.THR, ...
	if device.name == "uart" && session.uart != nil {
		name = fmt.tprintf("uart.%s", devices.uart_register_name(session.uart, address - device.base, writing))
	}
	if name == "" {
		name = fmt.tprintf("%s +0x%x", device.name, address - device.base)
	}
	value, _ := rv.machine_peek(&session.machine, address, size) // peek: no side effects
	wrapped_text(fmt.tprintf("0x%x is a device register, not memory:", address), ui.text_config(.Code_Small, colors.text))
	wrapped_text(fmt.tprintf("  %s = %s", name, value_text(value)), ui.text_config(.Code_Small, colors.accent))
	wrapped_text(
		"The Devices tab shows every register of the device, with what its value means; the one the next instruction uses is coloured there.",
		ui.text_config(.Code_Small, colors.text_dim),
	)
}

// One word (size 4) or byte (size 1) in hex, "--" outside RAM, coloured
// if the next access or the last change overlaps it.
@(private)
memory_cell :: proc(session: ^state.Session, address: u64, size: u64, access: state.Memory_Access, changed: state.Memory_Access) -> ui.Table_Cell {
	colors := ui.palette()
	text := "--------" if size == 4 else "--"
	if rv.bus_is_ram(&session.machine.bus, address, size) {
		value, _ := rv.machine_peek(&session.machine, address, size)
		text = fmt.tprintf("%08x", value) if size == 4 else fmt.tprintf("%02x", value)
	}

	color := colors.text
	background := ui.COLOR_NONE
	pc, _ := state.pc_physical(session)
	instruction := state.Memory_Access{.Load, pc, 4, 0}
	if overlaps(address, size, instruction) {
		background = colors.current_line
	}
	if access.kind != .None && overlaps(address, size, access) {
		color = field_color(.Rs1) if access.kind == .Load else field_color(.Rd)
		background = colors.current_line
	}
	if changed.kind != .None && overlaps(address, size, changed) {
		background = colors.changed
	}
	return {text = text, color = color, background = background}
}

// True if [address, address + size) and the access's range share a byte.
@(private)
overlaps :: proc(address: u64, size: u64, access: state.Memory_Access) -> bool {
	return address < access.address + access.size && access.address < address + size
}
