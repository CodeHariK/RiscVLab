package tinydbg

import clay "../../emulator/vendor/clay-odin"
import rl "vendor:raylib"
import ui "../../emulator/debugger/ui"

// The controls:
//   Programs (button, or P)           the Programs window (window_programs.odin),
//                                     which then takes every key and click
//   a click on the Console            typing goes to the UART (panel_console.odin)
//                                     until Esc or a click elsewhere; the
//                                     arrows still step
//   Reset  (button)                   load the program again
//   Prev   (button, or left arrow)    go back one instruction (by replay:
//                                     session_prev)
//   Step   (button, or right arrow)   run one instruction
//   a panel's tab buttons             which tab it shows (panels.odin)
//   the mouse wheel on the code panel scrolls it (code_scroll.odin)
//   Theme  (button)                   light or dark
// Checked before the frame's layout is built, against the last frame's
// layout (the usual way with Clay).

BUTTON_RESET :: "ResetButton"
BUTTON_PREV :: "PrevButton"
BUTTON_STEP :: "StepButton"
BUTTON_THEME :: "ThemeButton"

handle_input :: proc(session: ^Session) {
	if programs_window.open {
		programs_window_input(session)
		return
	}
	typing := console_input(session)
	if clicked(BUTTON_PROGRAMS) || (!typing && rl.IsKeyPressed(.P)) {
		programs_window_open(session)
		return
	}
	if clicked(BUTTON_RESET) {
		session_restart(session)
	}
	if clicked(BUTTON_PREV) || rl.IsKeyPressed(.LEFT) || rl.IsKeyPressedRepeat(.LEFT) {
		session_prev(session)
	}
	if clicked(BUTTON_STEP) || rl.IsKeyPressed(.RIGHT) || rl.IsKeyPressedRepeat(.RIGHT) {
		session_step(session)
	}
	panel_input(session)
	memory_input(session)
	disassembly_input(session)
	code_scroll_input()
	if clicked(BUTTON_THEME) {
		ui.settings_next_theme()
		settings_save(session)
	}
}

clicked :: proc(id: string) -> bool {
	return rl.IsMouseButtonPressed(.LEFT) && clay.PointerOver(clay.ID(id))
}
