package tinydbg

import "core:fmt"
import "core:os"
import "core:path/filepath"
import m "../machine"

// The program being debugged: its file (kept, so Reset can load it again)
// and how far it has run. The machine itself is the machine package's
// state (machine/).

Session :: struct {
	path:      string,
	name:      string, // the file's name, for the toolbar
	file:      []u8,
	input:     string, // --input: the UART's typed input
	steps:     int, // steps run since the program was loaded
	stopped:   m.Stop, // why it stopped; .None while it can go on
	last_pc:   u32, // where the last step ran (its trace line)
	last:      m.Effect, // what the last step did
	has_last:  bool,
	console:   [dynamic]u8, // what the program printed through the UART
	// The traps not yet returned from, newest last: each one's frame
	// address (sp just after the trap). The Registers panel shows the
	// newest one; an iret drops it.
	frames:    [dynamic]u32,
	// The CSRs before the last step (CSR_ROWS order, panel_csrs.odin):
	// the ones it changed are highlighted.
	csrs_before: [len(CSR_ROWS)]u32,
	// Has a trap (taken, or stopping the machine) set scause and stval yet?
	has_cause: bool,
}

// The session whose program is running: the UART's output goes there.
@(private = "file")
current: ^Session

// Opens the program at `path` (an absolute path, kept: the caller's
// string must last) with `input` as its typed input. If it can't be read
// or loaded, says why on the terminal and returns false; the program that
// was open stays open if the file couldn't be read.
session_open :: proc(session: ^Session, path: string, input: string) -> bool {
	file, error := os.read_entire_file(path, context.allocator)
	if error != nil {
		fmt.eprintfln("tinydbg: cannot read %s: %v", path, error)
		return false
	}
	delete(session.file)
	session.path = path
	session.name = filepath.base(path)
	session.file = file
	session.input = input
	if load_error := session_reset(session); load_error != "" {
		fmt.eprintfln("tinydbg: cannot load %s: %s", path, load_error)
		return false
	}
	return true
}

// The program loaded again, the machine as it starts.
session_reset :: proc(session: ^Session) -> string {
	error := m.machine_load(session.file, transmute([]u8)session.input)
	current = session
	m.uart_output = console_output
	session.steps = 0
	session.stopped = .None
	session.has_last = false
	session.has_cause = false
	clear(&session.console)
	clear(&session.frames)
	return error
}

// Runs one step, unless the machine has stopped.
session_step :: proc(session: ^Session) {
	if session.stopped != .None {
		return
	}
	session.last_pc = m.cpu.pc
	session.csrs_before = csr_values()
	session.stopped = m.cpu_step()
	session.last = m.effect
	session.has_last = true
	session.steps += 1
	if session.last.trapped {
		append(&session.frames, m.cpu.x[2]) // sp = the frame, after a trap
		session.has_cause = true
	}
	if session.last.returned && len(session.frames) > 0 {
		pop(&session.frames)
	}
	#partial switch session.stopped {
	case .None, .Wait_Forever, .Step_Limit:
	case:
		session.has_cause = true // a trap with no handler: scause says which
	}
}

// Goes back one step, by replay: loads the program again and runs the
// steps before the last one. The machine does the same thing every time
// (time counts steps, the UART's input is the same), so it ends exactly
// where it was a step ago, and nothing has to be recorded on the way
// forward. People step a few hundred instructions by hand, so the replay
// is quick.
session_prev :: proc(session: ^Session) {
	if session.steps == 0 {
		return
	}
	target := session.steps - 1
	session_reset(session)
	for session.steps < target && session.stopped == .None {
		session_step(session)
	}
}

@(private = "file")
console_output :: proc(c: u8) {
	append(&current.console, c)
}
