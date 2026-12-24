package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Devices tab (side panel): each device's registers, their values
// and what they mean, in memory-map order (docs/machine.md):
//
//   Interrupt controller  f0001000
//   PENDING  f0001000  00000001  UART=1 disk=0: asking for attention
//   ENABLE   f0001004  00000001  UART=1 disk=0: passed on as SEIP
//   UART  f0002000
//   DATA     f0002000  00000068  next typed byte: 'h' (a load takes it)
//   STATUS   f0002004  00000001  a typed byte is waiting
//   CONTROL  f0002008  00000001  interrupt while a typed byte waits
//   Disk  f0003000
//   BLOCK    f0003000  00000001  the block a command uses
//   ADDR     f0003004  80010000  its buffer in RAM (physical)
//   STATUS   f000300c  00000001  BUSY: reading block 1 into 80010000,
//                                done at time 145 (in 86 steps)
//   SIZE     f0003014  00000004  4 blocks (4 KB)
//
// The values are worked out without reading the registers, so looking
// takes nothing: a load from DATA would take the typed byte. The
// register the next instruction uses is coloured (load: rs1's colour,
// store: rd's) on the current-line background; the one the last step
// used has the changed background.

devices_tab :: proc(session: ^Session) {
	colors := ui.palette()
	next := next_access()
	last := session.last_access
	rows := make([dynamic]ui.Table_Row, 0, 12, context.temp_allocator)

	device_heading(&rows, "Interrupt controller", m.INTC_BASE)
	pending := m.intc_pending()
	device_row(&rows, "PENDING", m.INTC_BASE + m.INTC_PENDING, pending, fmt.tprintf("%s: asking for attention", device_bits(pending)), next, last)
	device_row(&rows, "ENABLE", m.INTC_BASE + m.INTC_ENABLE, m.intc_enable, fmt.tprintf("%s: allowed to interrupt", device_bits(m.intc_enable)), next, last)
	seip := "on: the CPU sees a device interrupt" if pending & m.intc_enable != 0 else "off"
	append(&rows, ui.Table_Row{cells = ui.cells({text = fmt.tprintf("SEIP (PENDING & ENABLE) %s", seip)}), color = colors.text_dim, span = true})

	device_heading(&rows, "UART", m.UART_BASE)
	data, data_meaning := uart_data()
	device_row(&rows, "DATA", m.UART_BASE + m.UART_DATA, data, data_meaning, next, last)
	status := u32(1) if m.uart_has_input() else 0
	device_row(&rows, "STATUS", m.UART_BASE + m.UART_STATUS, status, "a typed byte is waiting" if status != 0 else "nothing typed", next, last)
	control := "interrupt while a typed byte waits" if m.uart_control & 1 != 0 else "no interrupt (the program polls STATUS)"
	device_row(&rows, "CONTROL", m.UART_BASE + m.UART_CONTROL, m.uart_control, control, next, last)
	append(&rows, ui.Table_Row{
		cells = ui.cells({text = fmt.tprintf("%d bytes sent so far (the Console)", len(session.console))}),
		color = colors.text_dim,
		span = true,
	})

	device_heading(&rows, "Disk", m.DISK_BASE)
	disk := m.disk
	device_row(&rows, "BLOCK", m.DISK_BASE + m.DISK_BLOCK, disk.block, "the block a command uses", next, last)
	device_row(&rows, "ADDR", m.DISK_BASE + m.DISK_ADDR, disk.addr, "its 1024-byte buffer in RAM (physical: the disk doesn't use the page table)", next, last)
	device_row(&rows, "COMMAND", m.DISK_BASE + m.DISK_COMMAND, 0, "write 1: read the block into the buffer, 2: write the buffer to it", next, last)
	device_row(&rows, "STATUS", m.DISK_BASE + m.DISK_STATUS, disk.status, disk_status_meaning(), next, last)
	device_row(&rows, "ACK", m.DISK_BASE + m.DISK_ACK, 0, "write: DONE off (and the disk's interrupt with it)", next, last)
	blocks := m.disk_blocks()
	size := fmt.tprintf("%d blocks (%d KB)", blocks, blocks) if blocks > 0 else "no disk: every command ends in ERROR"
	device_row(&rows, "SIZE", m.DISK_BASE + m.DISK_SIZE, blocks, size, next, last)

	options := ui.TABLE_LIST
	if box, found := panel_box(.Side); found {
		options.width = box.width - 2 * ui.PANEL_PADDING // the meanings wrap
	}
	ui.table(clay.ID("DeviceTable"), rows[:], options)
}

// What the disk is doing: idle, busy with a command (until when), or done
// with it (and if it couldn't be done, why).
@(private = "file")
disk_status_meaning :: proc() -> string {
	disk := m.disk
	what := fmt.tprintf("reading block %d into %08x", disk.from, disk.buffer)
	if disk.command == m.DISK_WRITE {
		what = fmt.tprintf("writing %08x to block %d", disk.buffer, disk.from)
	}
	switch {
	case disk.status & m.DISK_BUSY != 0:
		left := disk.done_at - m.cpu.time
		return fmt.tprintf("BUSY: %s, done at time %d (in %d step%s)", what, disk.done_at, left, "" if left == 1 else "s")
	case disk.status & m.DISK_ERROR != 0:
		why := "the buffer isn't all in RAM"
		if m.disk_blocks() == 0 {
			why = "there is no disk"
		} else if disk.from >= m.disk_blocks() {
			why = fmt.tprintf("block %d is past the end (%d blocks)", disk.from, m.disk_blocks())
		}
		if disk.status & m.DISK_DONE == 0 {
			return fmt.tprintf("ERROR: %s (DONE ACKed; the next command clears it)", why)
		}
		return fmt.tprintf("DONE, ERROR: %s, nothing copied; ACK to clear DONE", why)
	case disk.status & m.DISK_DONE != 0:
		done := fmt.tprintf("block %d read into %08x", disk.from, disk.buffer)
		if disk.command == m.DISK_WRITE {
			done = fmt.tprintf("%08x written to block %d", disk.buffer, disk.from)
		}
		return fmt.tprintf("DONE: %s; ACK to clear", done)
	}
	return "idle: no command running"
}

// DATA's value as a load would see it, without taking the byte.
@(private = "file")
uart_data :: proc() -> (value: u32, meaning: string) {
	if !m.uart_has_input() {
		return 0, "nothing typed: a load reads 0; a store sends a byte"
	}
	c := m.uart_input[m.uart_input_next]
	shown := fmt.tprintf("'%c'", rune(c)) if c >= ' ' && c <= '~' else fmt.tprintf("0x%02x", c)
	if c == '\n' {
		shown = "'\\n'"
	}
	return u32(c), fmt.tprintf("the next typed byte: %s (a load takes it); a store sends a byte", shown)
}

// "UART=1 disk=0": the device bits of PENDING or ENABLE.
@(private = "file")
device_bits :: proc(value: u32) -> string {
	return fmt.tprintf("UART=%d disk=%d", value & m.DEVICE_UART, (value & m.DEVICE_DISK) >> 1)
}

@(private = "file")
device_heading :: proc(rows: ^[dynamic]ui.Table_Row, name: string, base: u32) {
	colors := ui.palette()
	append(rows, ui.Table_Row{cells = ui.cells({text = fmt.tprintf("%s  %08x", name, base)}), color = colors.title, span = true})
}

// A register: name, address, value, meaning; coloured if the next
// instruction or the last step uses it.
@(private = "file")
device_row :: proc(rows: ^[dynamic]ui.Table_Row, name: string, address: u32, value: u32, meaning: string, next: Access, last: Access) {
	colors := ui.palette()
	row := ui.Table_Row{
		cells = ui.cells(
			{text = name},
			{text = fmt.tprintf("%08x", address), color = colors.text_dim},
			{text = fmt.tprintf("%08x", value)},
			{text = meaning, color = colors.text_dim},
		),
	}
	if access_overlaps(last, address, 4) {
		row.background = colors.changed
	}
	if access_overlaps(next, address, 4) {
		row.background = colors.current_line
		row.color = field_color(Field_Kind.Rs1 if next.kind == .Load else Field_Kind.Rd)
	}
	append(rows, row)
}
