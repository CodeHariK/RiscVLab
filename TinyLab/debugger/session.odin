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
}

// The session whose program is running: the UART's output goes there.
@(private = "file")
current: ^Session

session_open :: proc(session: ^Session, path: string, input: string) -> bool {
	file, error := os.read_entire_file(path, context.allocator)
	if error != nil {
		fmt.eprintfln("tinydbg: cannot read %s: %v", path, error)
		return false
	}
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
	clear(&session.console)
	return error
}

// Runs one step, unless the machine has stopped.
session_step :: proc(session: ^Session) {
	if session.stopped != .None {
		return
	}
	session.last_pc = m.cpu.pc
	session.stopped = m.cpu_step()
	session.last = m.effect
	session.has_last = true
	session.steps += 1
}

@(private = "file")
console_output :: proc(c: u8) {
	append(&current.console, c)
}
