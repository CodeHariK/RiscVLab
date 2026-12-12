package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Registers tab: pc, then x0..x31 with their ABI names; the
// register the last step wrote is highlighted. While a trap is being
// handled (taken, no iret yet), a last column shows its trap frame: what
// the CPU saved, and what iret will load back.
//
//            now        frame 81ffff70
//   pc       80000100   80000008
//   x1  ra   00000000   00000000
//   ...
//   status              SPP=kernel SPIE=0
//
// A slot the last step stored to is highlighted too (a handler changing
// the saved pc, say).

registers :: proc(session: ^Session) {
	colors := ui.palette()
	frame, has_frame := newest_frame(session)
	rows := make([dynamic]ui.Table_Row, 0, 35, context.temp_allocator)
	if has_frame {
		append(&rows, ui.Table_Row{
			cells = ui.cells({}, {}, {text = "now"}, {}, {text = fmt.tprintf("frame %08x", frame)}),
			color = colors.text_dim,
		})
	}
	append(&rows, ui.Table_Row{
		cells = ui.cells({text = "pc"}, {}, {text = fmt.tprintf("%08x", m.cpu.pc)}, {}, frame_cell(session, frame, 0, has_frame)),
		color = colors.accent,
	})
	changed := -1
	if session.has_last && session.last.rd != 0 {
		changed = int(session.last.rd)
	}
	for r in 0 ..< 32 {
		value := m.cpu.x[r]
		saved := frame_cell(session, frame, u32(4 * r), has_frame && r != 0) // x0 isn't saved: its slot is pc's
		append(&rows, ui.Table_Row{
			cells = ui.cells(
				{text = fmt.tprintf("x%d", r)},
				{text = m.REGISTER_NAMES[r]},
				{text = fmt.tprintf("%08x", value)},
				{text = small_number(value, r == changed), color = colors.text_dim},
				saved,
			),
			background = colors.changed if r == changed else ui.COLOR_NONE,
		})
	}
	if has_frame {
		status := frame_cell(session, frame, m.FRAME_STATUS, true)
		if word, ok := m.ram_read(frame + m.FRAME_STATUS, 4); ok {
			status.text = fmt.tprintf(
				"SPP=%s SPIE=%d",
				"kernel" if word & m.STATUS_SPP != 0 else "user",
				1 if word & m.STATUS_SPIE != 0 else 0,
			)
		}
		append(&rows, ui.Table_Row{cells = ui.cells({text = "status"}, {}, {}, {}, status), color = colors.accent})
	}
	ui.table(clay.ID("RegisterTable"), rows[:])
}

// The newest trap's frame, if a trap is being handled.
@(private = "file")
newest_frame :: proc(session: ^Session) -> (u32, bool) {
	if len(session.frames) == 0 {
		return 0, false
	}
	return session.frames[len(session.frames) - 1], true
}

// The frame's word at `offset`, highlighted if the last step stored to
// it; empty without a frame.
@(private = "file")
frame_cell :: proc(session: ^Session, frame: u32, offset: u32, show: bool) -> ui.Table_Cell {
	if !show {
		return {}
	}
	colors := ui.palette()
	address := frame + offset
	word, ok := m.ram_read(address, 4)
	if !ok {
		return {text = "--------", color = colors.text_dim}
	}
	cell := ui.Table_Cell{text = fmt.tprintf("%08x", word), color = colors.text_dim}
	last := session.last
	if session.has_last && last.store_size != 0 && last.store_addr < address + 4 && address < last.store_addr + last.store_size {
		cell.background = colors.changed
		cell.color = colors.text
	}
	return cell
}

// A register's value in decimal too, when it looks like a number rather
// than an address or a bit pattern (-65535..65535). 0 only for the
// register the last step wrote (`written`): that it wrote a 0 is news,
// the other zeros aren't.
@(private = "file")
small_number :: proc(value: u32, written: bool) -> string {
	n := i32(value)
	if (n == 0 && !written) || n > 0xffff || n < -0xffff {
		return ""
	}
	return fmt.tprintf("%d", n)
}
