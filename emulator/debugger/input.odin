package rvdbg

import clay "../vendor/clay-odin"
import rl "vendor:raylib"
import ui "ui"
import view "view"
import state "state"

// The debugger's only controls:
//   Reset  (button)                     reload the program, back to the first instruction
//   Prev   (button or left arrow)       undo one instruction
//   Next   (button or right arrow)      run one instruction
//   Run    (button or R)                run fast to a breakpoint; again (or Esc) stops
//   a click on a Disassembly line       set or clear a breakpoint there
//   a click on the Console panel        type to the program (Esc stops)
// Holding an arrow key repeats it. While typing to the program, the
// keyboard is the program's: the keys above work from their buttons. The Theme button on the right of the
// toolbar switches between light and dark (see settings.odin), Reset
// layout puts the panels back where they started, and the
// panels' tabs pick what each shows (view/panel.odin). The Programs (P) and
// Docs (D) buttons open their windows, which have their own keys
// (modal_input.odin). The mouse wheel scrolls the side panel (handled by
// Clay) and the code panel.
//
// Handled before the frame's layout is built, using the previous frame's
// layout for hover tests (the usual pattern with Clay).

CODE_SCROLL_LINES_PER_NOTCH :: 3


handle_input :: proc(session: ^state.Session) {
	// Typing to the program (the Console tab): the keyboard is its.
	typing := view.display.console_typing
	if typing {
		console_typing_input(session)
	}
	// The Programs and Docs windows: while one is open it has the keyboard
	// and the mouse (modal_input.odin).
	if handle_windows(session, keys = !typing) {
		view.display.console_typing = false
		return
	}
	// A click on the Console panel starts typing; one anywhere else stops.
	if rl.IsMouseButtonPressed(.LEFT) {
		view.display.console_typing = clay.PointerOver(clay.ID("Panel", u32(view.Panel.Console)))
	}

	// Dragging a divider or a panel (panel_layout.odin) takes the mouse.
	dragging := view.handle_panel_input()
	if view.panel_layout_changed {
		view.panel_layout_changed = false
		settings_save(session)
	}
	if dragging {
		return
	}
	if button_clicked(view.BUTTON_ID_RESET) {
		state.session_reset(session)
		view.display.code_scroll = 0
	}
	if button_clicked(view.BUTTON_ID_RUN) || (!typing && rl.IsKeyPressed(.R)) {
		if session.running {
			state.session_run_stop(session)
		} else {
			state.session_run_start(session)
		}
		view.display.code_scroll = 0
	}
	if session.running && !typing && rl.IsKeyPressed(.ESCAPE) {
		state.session_run_stop(session)
	}
	if rl.IsMouseButtonPressed(.LEFT) {
		for address, line in view.display.code_line_addresses {
			if address != 0 && clay.PointerOver(clay.ID(view.CODE_LINE_ID, u32(line))) {
				state.session_toggle_breakpoint(session, address)
				break
			}
		}
	}
	if button_clicked(view.BUTTON_ID_PREV) || (!typing && key_pressed(.LEFT)) {
		state.session_prev(session)
		view.display.code_scroll = 0
	}
	if button_clicked(view.BUTTON_ID_NEXT) || (!typing && key_pressed(.RIGHT)) {
		state.session_next(session)
		view.display.code_scroll = 0
	}
	// The mouse wheel scrolls the code panel through the whole program.
	// Detailed steps are tall blocks, newest first: one step per notch,
	// and scrolling down goes back in time.
	if tab, over := view.code_tab_under_pointer(session); over {
		if tab == .Steps && view.display.steps_detailed {
			view.display.code_scroll -= rl.GetMouseWheelMove()
		} else {
			view.display.code_scroll -= rl.GetMouseWheelMove() * CODE_SCROLL_LINES_PER_NOTCH
		}
	}
	// The rest change what settings_file.odin keeps: save after each.
	changed := false
	if button_clicked(view.BUTTON_ID_THEME) {
		ui.settings_next_theme()
		changed = true
	}
	if button_clicked(view.BUTTON_ID_RESET_LAYOUT) {
		view.reset_panel_layout()
		view.display.selected_tab = view.DEFAULT_SELECTED_TABS
		changed = true
	}
	// A tab button selects that tab in its panel.
	for panel in view.Panel {
		for tab in view.panel_tabs[panel] {
			if button_clicked(view.tab_ids[tab]) {
				view.display.selected_tab[panel] = tab
				changed = true
			}
		}
	}
	if button_clicked(view.TAB_ID_STEPS_COMPACT) {
		view.display.steps_detailed = false
		view.display.code_scroll = 0
		changed = true
	}
	if button_clicked(view.TAB_ID_STEPS_DETAILED) {
		view.display.steps_detailed = true
		view.display.code_scroll = 0
		changed = true
	}
	if button_clicked(view.TAB_ID_MEMORY_WORDS) {
		view.display.memory_layout = .Words
		changed = true
	}
	if button_clicked(view.TAB_ID_MEMORY_BYTES) {
		view.display.memory_layout = .Bytes
		changed = true
	}
	if changed {
		settings_save(session)
	}
}

button_clicked :: proc(id: string) -> bool {
	return rl.IsMouseButtonPressed(.LEFT) && clay.PointerOver(clay.ID(id))
}

key_pressed :: proc(key: rl.KeyboardKey) -> bool {
	return rl.IsKeyPressed(key) || rl.IsKeyPressedRepeat(key)
}

// The keys typed to the program while the Console tab has the keyboard:
// characters as they are, Enter as '\r' and Backspace as 0x7f (what a
// terminal sends, as with rvemu --console), Tab, and Ctrl-A .. Ctrl-Z
// (xv6: Ctrl-D ends input, Ctrl-P lists processes, Ctrl-U erases the
// line). Esc stops typing.
@(private = "file")
console_typing_input :: proc(session: ^state.Session) {
	typed := make([dynamic]u8, context.temp_allocator)
	control := rl.IsKeyDown(.LEFT_CONTROL) || rl.IsKeyDown(.RIGHT_CONTROL)
	for {
		character := rl.GetCharPressed()
		if character == 0 {
			break
		}
		if character >= ' ' && character <= '~' && !control {
			append(&typed, u8(character))
		}
	}
	if key_pressed(.ENTER) || key_pressed(.KP_ENTER) {
		append(&typed, '\r')
	}
	if key_pressed(.BACKSPACE) {
		append(&typed, 0x7f)
	}
	if key_pressed(.TAB) {
		append(&typed, '\t')
	}
	if control {
		for key in rl.KeyboardKey.A ..= rl.KeyboardKey.Z {
			if rl.IsKeyPressed(key) {
				append(&typed, u8(int(key) - int(rl.KeyboardKey.A) + 1))
			}
		}
	}
	if rl.IsKeyPressed(.ESCAPE) {
		view.display.console_typing = false
	}
	state.session_type(session, typed[:])
}
