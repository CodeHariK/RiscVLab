package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The window:
//
//   +----------------------------------------------------------------+
//   | [Programs] [Reset] [< Prev] [Step >]   program  step  pc  mode  |
//   +-----------------------------+-----------------+----------------+
//   | Disassembly                 | Registers       | CSRs           |
//   | the code around pc          | pc, x0..x31,    | the mode, each |
//   +-----------------------------+ and the trap    | CSR and what   |
//   | Encoding                    | frame being     | it means       |
//   | the instruction at pc       | handled         |                |
//   +-----------------------------+-----------------+----------------+
//
// Each panel is in its own file: panel_disassembly.odin, panel_encoding.odin,
// panel_registers.odin, panel_csrs.odin.
//
// Built again every frame from the machine's state; its strings use the
// temp allocator, freed once the frame is drawn.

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
			if clay.UI(clay.ID("CodeColumn"))({
				layout = {sizing = {clay.SizingPercent(0.46), clay.SizingGrow()}, layoutDirection = .TopToBottom, childGap = ui.PANEL_GAP},
			}) {
				if clay.UI(clay.ID("DisassemblyPanel"))(panel_style({clay.SizingGrow(), clay.SizingGrow()})) {
					panel_title("Disassembly")
					disassembly(session)
				}
				if clay.UI(clay.ID("EncodingPanel"))(panel_style({clay.SizingGrow(), clay.SizingFit()})) {
					panel_title("Encoding (the instruction at pc)")
					encoding_panel()
				}
			}
			if clay.UI(clay.ID("RegistersPanel"))(panel_style({clay.SizingPercent(0.25), clay.SizingGrow()})) {
				panel_title("Registers")
				registers(session)
			}
			if clay.UI(clay.ID("CsrsPanel"))(panel_style({clay.SizingGrow(), clay.SizingGrow()})) {
				panel_title("CSRs")
				csrs(session)
			}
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
		return "stopped: wfi with nothing left that could wake it"
	case .Frame_Fault:
		return "stopped: a trap's frame couldn't be written"
	case .Ebreak, .Ecall, .Illegal, .Misaligned_Jump, .Load_Fault, .Store_Fault, .Fetch_Fault, .Interrupt:
		return fmt.tprintf("stopped: %s (no trap handler: stvec 0)", m.cause_name(m.csrs.scause))
	}
	return ""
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
