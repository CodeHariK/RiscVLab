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

// tinydbg: the TinyLab machine in a window, a step at a time.
//
//   tinydbg <program.elf> [--input TEXT] [--steps N] [--back N] [--screenshot FILE]
//
// The look (colours, fonts, buttons, tables) is RiscVLab's debugger's:
// this package uses its ui package as it is, and Clay and raylib from
// its vendor folder. What is TinyLab's own is the session (session.odin),
// the layout (layout.odin) and its panels (panel_*.odin, encoding.odin),
// and the controls (input.odin).
//
// --steps runs N steps after opening the program, --back then presses
// Prev N times, and --screenshot saves the window as a PNG once it has
// been drawn, then quits: a way to look at the UI without clicking.
// (--steps 16 --back 1 must look exactly like --steps 15.)

main :: proc() {
	os.exit(run())
}

run :: proc() -> int {
	options, ok := parse_arguments(os.args)
	if !ok {
		fmt.eprintln("usage: tinydbg <program.elf> [--input TEXT] [--steps N] [--back N] [--screenshot FILE]")
		return 2
	}
	session: Session
	if !session_open(&session, options.path, options.input) {
		return 1
	}
	for _ in 0 ..< options.steps {
		session_step(&session)
	}
	for _ in 0 ..< options.back {
		session_prev(&session)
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

Options :: struct {
	path:       string,
	input:      string,
	steps:      int,
	back:       int,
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
		case args[i] == "--steps" && has_value:
			i += 1
			steps, parsed := strconv.parse_int(args[i])
			if !parsed || steps < 0 {
				return {}, false
			}
			options.steps = steps
		case args[i] == "--back" && has_value:
			i += 1
			back, parsed := strconv.parse_int(args[i])
			if !parsed || back < 0 {
				return {}, false
			}
			options.back = back
		case args[i] == "--screenshot" && has_value:
			i += 1
			options.screenshot = args[i]
		case options.path == "" && !strings.has_prefix(args[i], "--"):
			options.path = args[i]
		case:
			return {}, false
		}
	}
	return options, options.path != ""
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
