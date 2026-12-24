package tinydbg

import "core:fmt"
import "core:os"
import "core:path/filepath"
import m "../machine"

// The program being debugged: its file (kept, so Reset can load it again)
// and how far it has run. The machine itself is the machine package's
// state (machine/).
//
// Typing in the Console is recorded with the step it came at, so Prev's
// replay hands each byte to the UART at the same moment, and the program
// does exactly what it did:
//
//   typed: {step 12, 'h'}, {step 12, 'i'}, {step 30, '\n'}
//
// A byte typed at step 12 is in the UART's input from step 12 on (before
// step 13 runs). Typing after going back drops what was typed later.

Session :: struct {
	path:      string,
	name:      string, // the file's name, for the toolbar
	file:      []u8,
	input:     string, // --input: typed ahead, before the program starts
	disk:      []u8, // the disk image (--disk; nil: no disk), loaded again at each reset
	steps:     int, // steps run since the program was loaded
	stopped:   m.Stop, // why it stopped; .None while it can go on
	last_pc:   u32, // where the last step ran (its trace line)
	last_code_pc: u32, // the same in the program's code (view.odin: code_address)
	last:      m.Effect, // what the last step did
	has_last:  bool,
	console:   [dynamic]u8, // what the program printed through the UART
	// The CSRs before the last step (CSR_ROWS order, panel_csrs.odin):
	// the ones it changed are highlighted.
	csrs_before: [len(CSR_ROWS)]u32,
	// Has a trap (taken, or stopping the machine) set scause and stval yet?
	has_cause: bool,
	typed:     [dynamic]Typed_Byte, // what was typed in the Console
	typed_fed: int, // how many of them the UART has been given
	// The UART's input: `input`, then the typed bytes given so far
	// (m.uart_input is this; it is set again whenever it grows).
	uart_bytes: [dynamic]u8,
	// The latest load or store any step made (the Memory tab's focus when
	// nothing newer is going on).
	recent_access: Access,
	last_access:   Access, // the load or store the last step made, if any
	symbols:    [dynamic]Symbol, // the program's names (symbols.odin)
	// The stacks in use, the calls and trap frames on each (calls.odin).
	stacks:     [dynamic]Stack,
	source:     Source, // for the Source tab (source.odin)
	has_source: bool,
}

Typed_Byte :: struct {
	step: int, // session.steps when it was typed
	char: u8,
}

// The session whose program is running: the UART's output goes there.
@(private = "file")
current: ^Session

// Opens the program at `path` (an absolute path, kept: the caller's
// string must last) with `input` as its typed input and the image at
// `disk_path` in its disk ("": no disk). If it can't be read or loaded,
// says why on the terminal and returns false, and the program that was
// open stays open, at the same step.
session_open :: proc(session: ^Session, path: string, input: string, disk_path: string) -> bool {
	file, error := os.read_entire_file(path, context.allocator)
	if error != nil {
		fmt.eprintfln("tinydbg: cannot read %s: %v", path, error)
		return false
	}
	disk: []u8
	if disk_path != "" {
		image, disk_error := os.read_entire_file(disk_path, context.allocator)
		if disk_error != nil {
			fmt.eprintfln("tinydbg: cannot read the disk image %s: %v", disk_path, disk_error)
			delete(file)
			return false
		}
		disk = image
	}
	// Load it first, before anything of the open program is let go: if
	// this machine can't run it, that one stays, as it was.
	if load_error := m.machine_load(file, transmute([]u8)input, disk); load_error != "" {
		fmt.eprintfln("tinydbg: cannot load %s: %s", path, load_error)
		delete(file)
		delete(disk)
		if session.file != nil {
			session_replay(session, session.steps) // the machine back where it was
		}
		return false
	}
	delete(session.file)
	session.path = path
	session.name = filepath.base(path)
	session.file = file
	session.input = input
	delete(session.disk)
	session.disk = disk
	clear(&session.typed) // a new program: nothing typed yet
	delete(session.symbols)
	session.symbols = symbols_load(file)
	source_free(&session.source)
	session.source, session.has_source = source_load(path)
	if load_error := session_reset(session); load_error != "" {
		fmt.eprintfln("tinydbg: cannot load %s: %s", path, load_error)
		return false
	}
	return true
}

// The program loaded again, the machine as it starts. What was typed is
// kept (Prev replays it); Reset forgets it first (session_restart).
session_reset :: proc(session: ^Session) -> string {
	clear(&session.uart_bytes)
	append(&session.uart_bytes, ..transmute([]u8)session.input)
	error := m.machine_load(session.file, session.uart_bytes[:], session.disk)
	current = session
	m.uart_output = console_output
	session.steps = 0
	session.stopped = .None
	session.has_last = false
	session.has_cause = false
	clear(&session.console)
	stacks_reset(&session.stacks)
	session.recent_access = {}
	session.last_access = {}
	session.typed_fed = 0
	feed_typed(session) // anything typed before the first step
	return error
}

// Reset: the program loaded again, and what was typed forgotten.
session_restart :: proc(session: ^Session) {
	clear(&session.typed)
	session_reset(session)
}

// A byte typed in the Console now, at this step. What was typed at later
// steps (before going back) is dropped: the program's future changes.
session_type :: proc(session: ^Session, char: u8) {
	for len(session.typed) > 0 && session.typed[len(session.typed) - 1].step > session.steps {
		pop(&session.typed)
	}
	append(&session.typed, Typed_Byte{session.steps, char})
	feed_typed(session)
}

// Gives the UART every typed byte whose step has come. If the program was
// waiting for ever (wfi with nothing that could wake it), it can go on
// now: the byte may wake it.
@(private = "file")
feed_typed :: proc(session: ^Session) {
	fed := false
	for session.typed_fed < len(session.typed) && session.typed[session.typed_fed].step <= session.steps {
		append(&session.uart_bytes, session.typed[session.typed_fed].char)
		session.typed_fed += 1
		fed = true
	}
	if fed {
		m.uart_input = session.uart_bytes[:] // the buffer may have moved
		if session.stopped == .Wait_Forever {
			session.stopped = .None
		}
	}
}

// Runs one step, unless the machine has stopped.
session_step :: proc(session: ^Session) {
	if session.stopped != .None {
		return
	}
	session.last_pc = m.cpu.pc
	session.last_code_pc = code_address(m.cpu.pc)
	session.csrs_before = csr_values()
	access := next_access()
	inst, _ := view_read(session.last_pc, 4)
	mode, sp := m.cpu.mode, m.cpu.x[2]
	session.stopped = m.cpu_step()
	session.last = m.effect
	session.last_access = {}
	if access.kind != .None && session.last.fetched {
		session.recent_access = access // the instruction ran (not an interrupt instead)
		session.last_access = access
	}
	session.has_last = true
	session.steps += 1
	stacks_step(&session.stacks, session.last, session.last_pc, inst, mode, sp)
	if session.last.trapped {
		session.has_cause = true
	}
	#partial switch session.stopped {
	case .None, .Wait_Forever, .Step_Limit:
	case:
		session.has_cause = true // a trap with no handler: scause says which
	}
	feed_typed(session) // what was typed at this step (a replay)
}

// Goes back one step, by replay: loads the program again and runs the
// steps before the last one. The machine does the same thing every time
// (time counts steps, the UART's input is the same), so it ends exactly
// where it was a step ago, and nothing has to be recorded on the way
// forward. People step a few hundred instructions by hand, so the replay
// is quick.
session_prev :: proc(session: ^Session) {
	if session.steps > 0 {
		session_replay(session, session.steps - 1)
	}
}

// The program loaded again and run to step `target` (as far as it goes).
session_replay :: proc(session: ^Session, target: int) {
	session_reset(session)
	for session.steps < target && session.stopped == .None {
		session_step(session)
	}
}

@(private = "file")
console_output :: proc(c: u8) {
	append(&current.console, c)
}
