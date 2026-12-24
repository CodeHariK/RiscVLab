package tinydbg

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import clay "../../emulator/vendor/clay-odin"
import rl "vendor:raylib"
import ui "../../emulator/debugger/ui"

// The Programs window: every test program (programs.odin), under its
// step's heading, with what it is about. Open it with the Programs
// button or the P key. RiscVLab's Programs window, cut down.
//
// While it is open it takes every key and click:
//   typing       goes into the search box (Backspace deletes); a program
//                matches when every word is in its name or description
//   Up / Down    choose a program
//   Enter        open the chosen one (a click on a program opens it too)
//   Esc          close; the search stays for next time
// It opens with the program that is open chosen and scrolled into view.

BUTTON_PROGRAMS :: "ProgramsButton"
BUTTON_PROGRAMS_CLOSE :: "ProgramsClose"
PROGRAM_ROW :: "ProgramRow" // + the program's index
PROGRAM_LIST :: "ProgramList"

Programs_Window :: struct {
	open:            bool,
	search:          ui.Search_Field,
	cursor:          int, // the chosen row, among the matches
	scroll_pending:  bool, // bring the chosen row into view
	failed:          int, // a program that couldn't be opened, or -1
}

programs_window := Programs_Window{failed = -1}

// The programs that match the search, in list order.
programs_matching :: proc() -> []int {
	query := ui.search_text(&programs_window.search)
	matches := make([dynamic]int, context.temp_allocator)
	for program, index in programs {
		text := strings.to_lower(strings.join({program.name, program.description}, " ", context.temp_allocator), context.temp_allocator)
		if ui.search_matches(query, text) {
			append(&matches, index)
		}
	}
	return matches[:]
}

// Opens the window with the program that is open chosen, scrolled into
// view (if the search still shows it).
programs_window_open :: proc(session: ^Session) {
	programs_window.open = true
	programs_window.scroll_pending = true
	for index, position in programs_matching() {
		if programs[index].path == session.path {
			programs_window.cursor = position
		}
	}
	ui.search_discard_typed() // the P that opened it
}

// This frame's keys and clicks, while the window is open.
programs_window_input :: proc(session: ^Session) {
	window := &programs_window
	if rl.IsKeyPressed(.ESCAPE) || clicked(BUTTON_PROGRAMS_CLOSE) {
		window.open = false
		return
	}
	if ui.search_type(&window.search) {
		window.cursor = 0
		window.scroll_pending = true
	}
	matches := programs_matching()
	if len(matches) == 0 {
		return
	}
	if rl.IsKeyPressed(.DOWN) || rl.IsKeyPressedRepeat(.DOWN) {
		window.cursor = min(window.cursor + 1, len(matches) - 1)
		window.scroll_pending = true
	}
	if rl.IsKeyPressed(.UP) || rl.IsKeyPressedRepeat(.UP) {
		window.cursor = max(window.cursor - 1, 0)
		window.scroll_pending = true
	}
	if rl.IsKeyPressed(.ENTER) || rl.IsKeyPressed(.KP_ENTER) {
		open_program(session, matches[clamp(window.cursor, 0, len(matches) - 1)])
		return
	}
	if rl.IsMouseButtonPressed(.LEFT) {
		for index in matches {
			if clay.PointerOver(clay.ID(PROGRAM_ROW, u32(index))) {
				open_program(session, index)
				return
			}
		}
	}
}

// Opens program `index` and closes the window; if it can't be opened the
// window stays and says so (why: on the terminal).
@(private = "file")
open_program :: proc(session: ^Session, index: int) {
	program := programs[index]
	if !session_open(session, program.path, program.input, program.disk) {
		programs_window.failed = index
		return
	}
	programs_window.failed = -1
	programs_window.open = false
	settings_save(session)
}

programs_window_layout :: proc(session: ^Session) {
	if programs_window.open {
		ui.modal_window("ProgramsWindow", "Programs", BUTTON_PROGRAMS_CLOSE, nil, programs_content, session)
	}
}

@(private = "file")
programs_content :: proc(data: rawptr) {
	session := (^Session)(data)
	window := &programs_window
	colors := ui.palette()
	ui.search_box("ProgramsSearch", &window.search, "Type to search programs")
	ui.modal_hint("Up / Down to choose, Enter to open, Esc to close")
	if window.failed >= 0 {
		message := fmt.tprintf("Could not open %s: see the terminal for why.", programs[window.failed].path)
		clay.TextDynamic(message, ui.text_config(.Code_Small, colors.stopped))
	}

	matches := programs_matching()
	window.cursor = clamp(window.cursor, 0, max(0, len(matches) - 1))
	if window.scroll_pending && len(matches) > 0 {
		row := clay.ID(PROGRAM_ROW, u32(matches[window.cursor]))
		if ui.scroll_into_view(clay.ID(PROGRAM_LIST), row) {
			window.scroll_pending = false
		}
	}
	if clay.UI(clay.ID(PROGRAM_LIST))({
		layout = {sizing = {clay.SizingGrow(), clay.SizingGrow()}, layoutDirection = .TopToBottom, childGap = 2},
		clip = {vertical = true, childOffset = clay.GetScrollOffset()},
	}) {
		if len(programs) == 0 {
			clay.TextDynamic("No test programs found: build them with make check.", ui.text_config(.Text, colors.text_dim))
			return
		}
		if len(matches) == 0 {
			clay.TextDynamic("No program matches the search.", ui.text_config(.Text, colors.text_dim))
		}
		step := ""
		for index, position in matches {
			program := programs[index]
			if program.step != step {
				step = program.step
				if clay.UI()({layout = {padding = {4, 4, 10, 4}}}) {
					title := step_title(step)
					clay.TextDynamic(title, ui.text_config(.Title, colors.title))
				}
			}
			program_row(session, index, position == window.cursor)
		}
	}
}

// One program: its name (marked if it is the one open) and what it is
// about. The chosen row has the current-line background.
@(private = "file")
program_row :: proc(session: ^Session, index: int, chosen: bool) {
	colors := ui.palette()
	program := programs[index]
	id := clay.ID(PROGRAM_ROW, u32(index))
	background := ui.COLOR_NONE
	if chosen {
		background = colors.current_line
	} else if clay.PointerOver(id) {
		background = colors.button_hover
	}
	if clay.UI(id)({
		layout = {sizing = {width = clay.SizingGrow()}, layoutDirection = .TopToBottom, padding = {8, 8, 4, 4}, childGap = 2},
		backgroundColor = background,
		cornerRadius = clay.CornerRadiusAll(4),
	}) {
		title := program.name
		if program.path == session.path {
			title = fmt.tprintf("%s   (open)", title)
		}
		if program.input != "" {
			title = fmt.tprintf("%s   input: %s", title, program.input)
		}
		if program.disk != "" {
			title = fmt.tprintf("%s   disk: %s", title, filepath.base(program.disk))
		}
		clay.TextDynamic(title, ui.text_config(.Text, colors.text))
		if program.description != "" {
			clay.TextDynamic(program.description, ui.text_config(.Code_Small, colors.text_dim))
		}
	}
}
