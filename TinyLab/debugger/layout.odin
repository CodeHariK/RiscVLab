package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The window:
//
//   +-------------------------------------------------------------+
//   | [Reset] [Step >]   program   step   pc   mode   status       |
//   +------------------------------------+------------------------+
//   | Disassembly                        | Registers              |
//   | the code around pc; pc's line      | pc, x0..x31; the one   |
//   | highlighted                        | the last step wrote    |
//   +------------------------------------+------------------------+
//
// Built again every frame from the machine's state; its strings use the
// temp allocator, freed once the frame is drawn.

// Lines of code shown above the pc's line.
LINES_BEFORE_PC :: 8
LINE_HEIGHT :: 24 // the Code font (18) + its padding and gap

build_layout :: proc(session: ^Session, frame_time: f32) -> clay.ClayArray(clay.RenderCommand) {
	colors := ui.palette()
	clay.BeginLayout()
	if clay.UI(clay.ID("Root"))({
		layout = {
			sizing = {clay.SizingGrow(), clay.SizingGrow()},
			layoutDirection = .TopToBottom,
			padding = clay.PaddingAll(ui.PANEL_GAP),
			childGap = ui.PANEL_GAP,
		},
		backgroundColor = colors.background,
	}) {
		toolbar(session)
		if clay.UI(clay.ID("Panels"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}, childGap = ui.PANEL_GAP}}) {
			if clay.UI(clay.ID("DisassemblyPanel"))(panel_style({clay.SizingPercent(0.62), clay.SizingGrow()})) {
				panel_title("Disassembly")
				disassembly(session)
			}
			if clay.UI(clay.ID("RegistersPanel"))(panel_style({clay.SizingGrow(), clay.SizingGrow()})) {
				panel_title("Registers")
				registers(session)
			}
		}
	}
	return clay.EndLayout(frame_time)
}

@(private = "file")
toolbar :: proc(session: ^Session) {
	colors := ui.palette()
	if clay.UI(clay.ID("Toolbar"))({layout = {sizing = {width = clay.SizingGrow()}, childGap = 8, childAlignment = {y = .Center}}}) {
		ui.button(BUTTON_RESET, "Reset")
		ui.button(BUTTON_STEP, "Step >")
		if clay.UI()({layout = {sizing = {width = clay.SizingFixed(16)}}}) {}
		mode := "kernel" if m.cpu.mode == .Kernel else "user"
		info := fmt.tprintf("%s    step %d    pc %08x    %s mode", session.name, session.steps, m.cpu.pc, mode)
		clay.TextDynamic(info, ui.text_config(.Code, colors.text_dim))
		if clay.UI()({layout = {sizing = {width = clay.SizingFixed(24)}}}) {}
		clay.TextDynamic(status_text(session), ui.text_config(.Text, colors.stopped if session.stopped != .None else colors.text))
		if clay.UI()({layout = {sizing = {width = clay.SizingGrow()}}}) {}
		ui.button(BUTTON_THEME, ui.settings_theme_label())
	}
}

// What happened last, in a few words.
@(private = "file")
status_text :: proc(session: ^Session) -> string {
	switch session.stopped {
	case .None:
		if !session.has_last {
			return "ready: Step (or the right arrow) runs the instruction at pc"
		}
		if session.last.trapped {
			return fmt.tprintf("took a trap: %s", m.cause_name(m.csrs.scause))
		}
		if session.last.returned {
			return "iret: back from the trap"
		}
		return ""
	case .Step_Limit:
		return "stopped"
	case .Wait_Forever:
		return "stopped: wfi with nothing left that could wake it"
	case .Frame_Fault:
		return "stopped: a trap's frame couldn't be written"
	case .Ebreak, .Ecall, .Illegal, .Misaligned_Jump, .Load_Fault, .Store_Fault, .Fetch_Fault, .Interrupt:
		return fmt.tprintf("stopped: %s (no trap handler: stvec 0)", m.cause_name(m.csrs.scause))
	}
	return ""
}

// The code around pc, a line per instruction: address, bits, text. The
// pc's line is highlighted; the instruction the last step ran is marked.
@(private = "file")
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

// pc, then x0..x31 with their ABI names; the register the last step wrote
// is highlighted.
@(private = "file")
registers :: proc(session: ^Session) {
	colors := ui.palette()
	rows := make([dynamic]ui.Table_Row, 0, 33, context.temp_allocator)
	append(&rows, ui.Table_Row{cells = ui.cells({text = "pc"}, {}, {text = fmt.tprintf("%08x", m.cpu.pc)}), color = colors.accent})
	changed := -1
	if session.has_last && session.last.rd != 0 {
		changed = int(session.last.rd)
	}
	for r in 0 ..< 32 {
		value := m.cpu.x[r]
		append(&rows, ui.Table_Row{
			cells = ui.cells(
				{text = fmt.tprintf("x%d", r)},
				{text = m.REGISTER_NAMES[r]},
				{text = fmt.tprintf("%08x", value)},
				{text = small_number(value), color = colors.text_dim},
			),
			background = colors.changed if r == changed else ui.COLOR_NONE,
		})
	}
	ui.table(clay.ID("RegisterTable"), rows[:])
}

// A register's value in decimal too, when it looks like a number rather
// than an address or a bit pattern (-65535..65535, not 0).
@(private = "file")
small_number :: proc(value: u32) -> string {
	n := i32(value)
	if n == 0 || n > 0xffff || n < -0xffff {
		return ""
	}
	return fmt.tprintf("%d", n)
}

@(private = "file")
panel_title :: proc(title: string) {
	colors := ui.palette()
	if clay.UI()({layout = {padding = {0, 0, 0, 8}}}) {
		clay.TextDynamic(title, ui.text_config(.Title, colors.title))
	}
}

@(private = "file")
panel_style :: proc(sizing: clay.Sizing) -> clay.ElementDeclaration {
	colors := ui.palette()
	return clay.ElementDeclaration {
		layout = {sizing = sizing, layoutDirection = .TopToBottom, padding = clay.PaddingAll(ui.PANEL_PADDING), childGap = 2},
		backgroundColor = colors.panel,
		cornerRadius = clay.CornerRadiusAll(ui.CORNER_RADIUS),
		border = {colors.border, clay.BorderOutside(ui.BORDER_WIDTH)},
		clip = {horizontal = true, vertical = true},
	}
}
