package tinydbg

import clay "../../emulator/vendor/clay-odin"
import rl "vendor:raylib"
import ui "../../emulator/debugger/ui"

// The controls:
//   Programs (button, or P)           the Programs window (window_programs.odin),
//                                     which then takes every key and click
//   Reset  (button)                   load the program again
//   Prev   (button, or left arrow)    go back one instruction (by replay:
//                                     session_prev)
//   Step   (button, or right arrow)   run one instruction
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
	if clicked(BUTTON_PROGRAMS) || rl.IsKeyPressed(.P) {
		programs_window_open()
		return
	}
	if clicked(BUTTON_RESET) {
		session_reset(session)
	}
	if clicked(BUTTON_PREV) || rl.IsKeyPressed(.LEFT) || rl.IsKeyPressedRepeat(.LEFT) {
		session_prev(session)
	}
	if clicked(BUTTON_STEP) || rl.IsKeyPressed(.RIGHT) || rl.IsKeyPressedRepeat(.RIGHT) {
		session_step(session)
	}
	if clicked(BUTTON_THEME) {
		ui.settings_next_theme()
		settings_save(session)
	}
}

clicked :: proc(id: string) -> bool {
	return rl.IsMouseButtonPressed(.LEFT) && clay.PointerOver(clay.ID(id))
}
