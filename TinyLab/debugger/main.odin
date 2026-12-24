package tinydbg

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import clay "../../emulator/vendor/clay-odin"
import rl "vendor:raylib"
import ui "../../emulator/debugger/ui"
import m "../machine"

// tinydbg: the TinyLab machine in a window, a step at a time.
//
//   tinydbg [program.elf] [--input TEXT] [--disk FILE] [--steps N] [--type TEXT] [--more N] [--back N] [--tab NAME]... [--bytes] [--short] [--programs] [--screenshot FILE]
//
// With no program it opens the one open last time (settings.odin), or
// else the first test program; the Programs button (or P) picks another.
// A test program gets its "# args: --input" text unless --input is given,
// and its "# args: --disk" image unless --disk is (machine/disk.odin:
// the machine works on a copy, the file never changes).
//
// The look (colours, fonts, buttons, tables) is RiscVLab's debugger's:
// this package uses its ui package as it is, and Clay and raylib from
// its vendor folder. What is TinyLab's own is the session (session.odin),
// the layout (layout.odin) and its panels (panel_*.odin, encoding.odin),
// and the controls (input.odin).
//
// For looking at the UI without clicking: --steps runs N steps after
// opening the program, --type then types TEXT in the Console (\n: Enter),
// --more runs N more steps, --back presses Prev N times, --tab shows a
// tab in its panel (Source, Disassembly, CSRs, ...; one --tab per
// panel), --bytes shows Memory as bytes, --short Disassembly in
// shorthand, --programs opens the Programs window, and --screenshot saves the window as a PNG once it
// has been drawn, then quits.
// (--steps 16 --back 1 must look exactly like --steps 15.)

main :: proc() {
	os.exit(run())
}

run :: proc() -> int {
	options, ok := parse_arguments(os.args)
	if !ok {
		fmt.eprintln("usage: tinydbg [program.elf] [--input TEXT] [--disk FILE] [--steps N] [--type TEXT] [--more N] [--back N] [--tab NAME]... [--bytes] [--short] [--programs] [--screenshot FILE]")
		return 2
	}
	// A scripted run (a picture for testing) leaves the settings alone.
	saving = options.steps == 0 && options.more == 0 && options.back == 0 && options.type == "" && !options.programs && len(options.tabs) == 0 && !options.bytes && !options.short && options.screenshot == ""
	m.path_recording = true // for the Path tab
	programs_load()
	last_program := settings_load()
	path, input, disk := choose_program(options, last_program)
	if path == "" {
		fmt.eprintln("tinydbg: no program: give one, or build the test programs (make check)")
		return 1
	}
	session: Session
	if !session_open(&session, path, input, disk) {
		return 1
	}
	for _ in 0 ..< options.steps {
		session_step(&session)
	}
	for c in transmute([]u8)options.type {
		session_type(&session, c)
	}
	for _ in 0 ..< options.more {
		session_step(&session)
	}
	for _ in 0 ..< options.back {
		session_prev(&session)
	}
	if options.programs {
		programs_window_open(&session)
	}
	for tab in options.tabs {
		selected_tab[tab_panel(tab)] = tab
	}
	if options.bytes {
		memory_layout = .Bytes
	}
	if options.short {
		disasm_short = true
	}

	clay_memory := init_clay()
	defer free(clay_memory)
	rl.SetTraceLogLevel(.ERROR) // raylib's start-up chatter off
	rl.SetConfigFlags({.VSYNC_HINT, .WINDOW_RESIZABLE, .MSAA_4X_HINT})
	rl.InitWindow(ui.WINDOW_WIDTH, ui.WINDOW_HEIGHT, "TinyLab debugger")
	defer rl.CloseWindow()
	rl.MaximizeWindow()
	rl.SetTargetFPS(60)
	rl.SetExitKey(.KEY_NULL) // Esc doesn't quit
	ui.load_fonts()

	// Redraw only when something happens: with event waiting on, a frame's
	// end sleeps until there is input. Every frame after a wait is followed
	// by one that doesn't wait, so sizes taken from the frame before settle.
	wait_after_frame := false
	frame := 0
	for !rl.WindowShouldClose() {
		defer free_all(context.temp_allocator)
		frame += 1
		if wait_after_frame && options.screenshot == "" {
			rl.EnableEventWaiting()
		} else {
			rl.DisableEventWaiting()
		}
		wait_after_frame = !wait_after_frame

		frame_time := min(rl.GetFrameTime(), 1.0 / 30.0)
		clay.SetLayoutDimensions({f32(rl.GetScreenWidth()), f32(rl.GetScreenHeight())})
		clay.SetPointerState(rl.GetMousePosition(), rl.IsMouseButtonDown(.LEFT))
		clay.UpdateScrollContainers(false, rl.GetMouseWheelMoveV(), frame_time)

		handle_input(&session)
		commands := build_layout(&session, frame_time)

		rl.BeginDrawing()
		rl.ClearBackground(rl.BLACK)
		ui.clay_raylib_render(&commands)
		if options.screenshot != "" && frame == SCREENSHOT_FRAME {
			saved := save_screenshot(options.screenshot)
			rl.EndDrawing()
			return 0 if saved else 1
		}
		rl.EndDrawing()
	}
	return 0
}

// The frame a --screenshot run saves: the first frames lay out with sizes
// from the frame before, which don't exist yet.
SCREENSHOT_FRAME :: 5

@(private = "file")
save_screenshot :: proc(path: string) -> bool {
	image := rl.LoadImageFromScreen()
	defer rl.UnloadImage(image)
	if !rl.ExportImage(image, strings.clone_to_cstring(path, context.temp_allocator)) {
		fmt.eprintfln("tinydbg: cannot write the screenshot to %s", path)
		return false
	}
	return true
}

// The program to open, its input and its disk image: the one given, else
// the last one (if it is still there), else the first test program.
@(private = "file")
choose_program :: proc(options: Options, last_program: string) -> (path: string, input: string, disk: string) {
	path = options.path
	if path == "" && last_program != "" && os.exists(last_program) {
		path = last_program
	}
	if path == "" && len(programs) > 0 {
		path = programs[0].path
	}
	if path == "" {
		return "", "", ""
	}
	path = strings.clone(absolute(path))
	input = options.input
	disk = strings.clone(absolute(options.disk)) if options.disk != "" else ""
	if index := program_find(path); index >= 0 {
		if !options.has_input {
			input = programs[index].input
		}
		if options.disk == "" {
			disk = programs[index].disk
		}
	}
	return path, input, disk
}

Options :: struct {
	path:       string,
	input:      string,
	has_input:  bool, // --input was given (perhaps as "")
	disk:       string, // --disk
	programs:   bool, // --programs
	tabs:       [dynamic]Tab, // --tab
	bytes:      bool, // --bytes
	short:      bool, // --short
	steps:      int,
	back:       int,
	type:       string, // --type, with \n made a newline
	more:       int,
	screenshot: string,
}

@(private = "file")
parse_arguments :: proc(args: []string) -> (options: Options, ok: bool) {
	for i := 1; i < len(args); i += 1 {
		has_value := i + 1 < len(args)
		switch {
		case args[i] == "--input" && has_value:
			i += 1
			options.input = args[i]
			options.has_input = true
		case args[i] == "--disk" && has_value:
			i += 1
			options.disk = args[i]
		case args[i] == "--steps" && has_value:
			i += 1
			steps, parsed := strconv.parse_int(args[i])
			if !parsed || steps < 0 {
				return {}, false
			}
			options.steps = steps
		case args[i] == "--type" && has_value:
			i += 1
			options.type, _ = strings.replace_all(args[i], "\\n", "\n")
		case args[i] == "--more" && has_value:
			i += 1
			more, parsed := strconv.parse_int(args[i])
			if !parsed || more < 0 {
				return {}, false
			}
			options.more = more
		case args[i] == "--back" && has_value:
			i += 1
			back, parsed := strconv.parse_int(args[i])
			if !parsed || back < 0 {
				return {}, false
			}
			options.back = back
		case args[i] == "--tab" && has_value:
			i += 1
			tab, found := tab_named(args[i])
			if !found {
				fmt.eprintfln("tinydbg: no tab called %s", args[i])
				return {}, false
			}
			append(&options.tabs, tab)
		case args[i] == "--bytes":
			options.bytes = true
		case args[i] == "--short":
			options.short = true
		case args[i] == "--programs":
			options.programs = true
		case args[i] == "--screenshot" && has_value:
			i += 1
			options.screenshot = args[i]
		case options.path == "" && !strings.has_prefix(args[i], "--"):
			options.path = args[i]
		case:
			return {}, false
		}
	}
	return options, true
}

// Gives Clay its memory and the text-measuring callback.
@(private = "file")
init_clay :: proc() -> rawptr {
	size := clay.MinMemorySize()
	memory := make([^]u8, size)
	arena := clay.CreateArenaWithCapacityAndMemory(c.size_t(size), memory)
	clay.Initialize(arena, {ui.WINDOW_WIDTH, ui.WINDOW_HEIGHT}, {handler = clay_error})
	clay.SetMeasureTextFunction(ui.measure_text, nil)
	return memory
}

@(private = "file")
clay_error :: proc "c" (error: clay.ErrorData) {
	context = runtime.default_context()
	fmt.eprintfln("clay error: %s", string(error.errorText.chars[:error.errorText.length]))
}
