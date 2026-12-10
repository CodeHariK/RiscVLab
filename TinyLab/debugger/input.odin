package tinydbg

import clay "../../emulator/vendor/clay-odin"
import rl "vendor:raylib"
import ui "../../emulator/debugger/ui"

// The controls:
//   Reset  (button)                   load the program again
//   Step   (button, or right arrow)   run one instruction
//   Theme  (button)                   light or dark
// Checked before the frame's layout is built, against the last frame's
// layout (the usual way with Clay).

BUTTON_RESET :: "ResetButton"
BUTTON_STEP :: "StepButton"
BUTTON_THEME :: "ThemeButton"

handle_input :: proc(session: ^Session) {
	if clicked(BUTTON_RESET) {
		session_reset(session)
	}
	if clicked(BUTTON_STEP) || rl.IsKeyPressed(.RIGHT) || rl.IsKeyPressedRepeat(.RIGHT) {
		session_step(session)
	}
	if clicked(BUTTON_THEME) {
		ui.settings_next_theme()
	}
}

@(private = "file")
clicked :: proc(id: string) -> bool {
	return rl.IsMouseButtonPressed(.LEFT) && clay.PointerOver(clay.ID(id))
}
