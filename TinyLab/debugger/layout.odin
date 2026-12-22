package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The window, RiscVLab's debugger's layout: three columns of panels
// above a bottom row (panels and their tabs: panels.odin):
//
//   +-----------------------------------------------------------------+
//   | [Programs] [Reset] [< Prev] [Step >]   program  step  pc  mode   |
//   +----------------------+-------------+----------------------------+
//   | Source | Disassembly | Registers   | CSRs                       |
//   | the code around pc   | pc, x0..x31 | the mode, the CSRs         |
//   |                      | (and the    |                            |
//   |                      | trap frame) |                            |
//   +----------------------+-------------+----------------------------+
//   | Encoding: the        | Path: the   | Console                    |
//   | instruction at pc    | last step   |                            |
//   +----------------------+-------------+----------------------------+
//
// Built again every frame from the machine's state; its strings use the
// temp allocator, freed once the frame is drawn.

CODE_WIDTH :: 0.46 // of the window: the code column
REGISTERS_WIDTH :: 0.25 // the registers column; the side column gets the rest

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
		if clay.UI(clay.ID("Columns"))({layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}, childGap = ui.PANEL_GAP}}) {
			draw_panel(session, .Code, {clay.SizingPercent(CODE_WIDTH), clay.SizingGrow()})
			draw_panel(session, .Registers, {clay.SizingPercent(REGISTERS_WIDTH), clay.SizingGrow()})
			draw_panel(session, .Side, {clay.SizingGrow(), clay.SizingGrow()})
		}
		// Each as wide as the column above it (last frame's), so they line
		// up; as tall as Encoding needs.
		if clay.UI(clay.ID("BottomRow"))({layout = {sizing = {clay.SizingGrow(), clay.SizingFit()}, childGap = ui.PANEL_GAP}}) {
			encoding_width := clay.SizingPercent(CODE_WIDTH)
			path_width := clay.SizingPercent(REGISTERS_WIDTH)
			if code, found := panel_box(.Code); found {
				encoding_width = clay.SizingFixed(code.width)
			}
			if registers, found := panel_box(.Registers); found {
				path_width = clay.SizingFixed(registers.width)
			}
			draw_panel(session, .Encoding, {encoding_width, clay.SizingFit()})
			draw_panel(session, .Path, {path_width, clay.SizingGrow()})
			draw_panel(session, .Console, {clay.SizingGrow(), clay.SizingGrow()})
		}
	}
	programs_window_layout(session) // on top, when open
	return clay.EndLayout(frame_time)
}

@(private = "file")
toolbar :: proc(session: ^Session) {
	colors := ui.palette()
	if clay.UI(clay.ID("Toolbar"))({layout = {sizing = {width = clay.SizingGrow()}, childGap = 8, childAlignment = {y = .Center}}}) {
		ui.button(BUTTON_PROGRAMS, "Programs")
		ui.button(BUTTON_RESET, "Reset")
		ui.button(BUTTON_PREV, "< Prev")
		ui.button(BUTTON_STEP, "Step >")
		if clay.UI()({layout = {sizing = {width = clay.SizingFixed(16)}}}) {}
		mode := "kernel" if m.cpu.mode == .Kernel else "user"
		info := fmt.tprintf("%s    step %d    pc %08x    %s mode", session.name, session.steps, m.cpu.pc, mode)
		if pa, ok := view_physical(m.cpu.pc); ok && pa != m.cpu.pc {
			info = fmt.tprintf("%s    step %d    pc %08x (physical %08x)    %s mode", session.name, session.steps, m.cpu.pc, pa, mode)
		}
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
			return "ready: Step (or the right arrow) runs the instruction at pc; Prev (the left arrow) goes back"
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
		return "waiting: wfi, and nothing can wake it but typed input (click the Console and type)"
	case .Frame_Fault:
		return "stopped: a trap's frame couldn't be written"
	case .Ebreak, .Ecall, .Illegal, .Misaligned_Jump, .Load_Fault, .Store_Fault, .Fetch_Fault, .Fetch_Page_Fault, .Load_Page_Fault, .Store_Page_Fault, .Interrupt:
		return fmt.tprintf("stopped: %s (no trap handler: stvec 0)", m.cause_name(m.csrs.scause))
	}
	return ""
}

panel_title :: proc(title: string) {
	colors := ui.palette()
	if clay.UI()({layout = {padding = {0, 0, 0, 8}}}) {
		clay.TextDynamic(title, ui.text_config(.Title, colors.title))
	}
}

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

// Text that wraps at the edge of panel `panel`. A panel clips, and in
// Clay a clipping element lets its children be as wide as they like, so
// text inside it only wraps in a box given the panel's width (last frame).
wrapped_text :: proc(panel: string, text: string, config: clay.TextElementConfig) {
	sizing := clay.Sizing{width = clay.SizingGrow()}
	if area := clay.GetElementData(clay.ID(panel)); area.found {
		sizing.width = clay.SizingFixed(max(area.boundingBox.width - 2 * ui.PANEL_PADDING, 100))
	}
	if clay.UI()({layout = {sizing = sizing}}) {
		clay.TextDynamic(text, config)
	}
}
