package state

import "core:fmt"
import "core:path/filepath"
import "core:strings"
import rv "../../core"
import devices "../../devices"
import loader "../../loader"

// One debugging session: the machine plus what the UI needs to know
// about it. All changes to the machine during debugging go through the
// three actions below, which match the three controls: Reset, Prev, Next.
Session :: struct {
	machine:      rv.Machine,
	// The machine's UART: what the program printed (Console tab), its
	// CLINT (the timer) and its PLIC (interrupt controller). The bus owns
	// them.
	uart:         ^devices.Uart,
	clint:        ^devices.Clint,
	plic:         ^devices.Plic,
	virtio:       ^devices.Virtio,
	// The program's bytes, kept so Reset can reload a fresh copy.
	image:        []u8,
	// Where the program starts and where its code is (from the loader).
	program:      loader.Program,
	// Where each instruction in the code starts (code_starts_build), for
	// the Disassembly tab: instructions are 2 or 4 bytes.
	code_starts:  [dynamic]u64,
	// The program's source and line table, if the build made one.
	source:       Source_Map,
	has_source:   bool,
	// Labels and variables from the ELF symbol table, sorted by address
	// (names point into `image`).
	symbols:      []loader.Symbol,
	// The most recent load or store, so the Memory tab can stay on the data
	// a program is working with. `access_trail` holds its value before each
	// Next, so Prev can put it back.
	last_access:  Memory_Access,
	access_trail: [dynamic]Memory_Access,
	// Every step taken since Reset, for the Steps view (timeline.odin),
	// newest last. Capped a little above the undo history's size: steps
	// that old can't be stepped back to anyway (see timeline_trim).
	timeline:     [dynamic]Timeline_Entry,
	// How many of the oldest steps were dropped from `timeline` (and
	// `access_trail`): timeline[i] is step number timeline_dropped + i + 1.
	timeline_dropped: int,
	// The step that last wrote each register, CSR and device register
	// (last_writes.odin).
	last_writes:  Last_Writes,
	program_name: string,
	// The file it was opened from (saved, to reopen it next time).
	program_path: string,
	// A disk image and typed input given on rvdbg's command line (--disk,
	// --input), for the program named there, as rvemu takes them: they
	// replace a lesson's "# Disk:" and "# Input:" lines, and are dropped
	// when another program is opened. Not owned (they are os.args).
	disk_path:    string,
	input:        string,
	// Set when the last Next raised a trap with no handler (EBREAK ends a
	// program). Next does nothing while stopped; Prev clears it.
	stopped:      Maybe(rv.Trap),
	// Set when the program asked to exit through `tohost` (riscv-tests):
	// its exit code. Next does nothing after that; Prev clears it.
	exited:       Maybe(u64),
	// What the step that led to the current state changed: the latest
	// Next, or after Prev the step before (nil at the start).
	last_step:    Maybe(rv.Undo_Record),
	// Exactly what the next Next will do, for the Encoding panel and Steps view (see
	// session_update_preview). nil when the program has ended.
	preview:      Maybe(Timeline_Entry),
	// Running fast (run.odin): the breakpoints (addresses the pc
	// reaches), whether a run is going on, how many steps it has run, why
	// the last one stopped, and how many steps ran fast just before the
	// oldest timeline entry (0: none, or they were trimmed away).
	breakpoints:  [dynamic]u64,
	running:      bool,
	run_steps:    u64,
	run_stop:     Run_Stop,
	fast_steps:   int,
}

// Opens the program file at `path` (the session then owns its bytes).
// Fails, leaving `session` untouched, if the file can't be read or isn't
// a loadable program.
session_open :: proc(session: ^Session, path: string) -> bool {
	image, read_ok := read_program(path)
	if !read_ok {
		return false
	}
	// Check it loads before replacing the current program.
	probe := rv.machine_create(rv.RAM_SIZE_DEFAULT, 0)
	_, error := loader.load_program(&probe, image)
	rv.machine_destroy(&probe)
	if error != nil {
		fmt.eprintfln("error: cannot load %s: %v", path, error)
		delete(image)
		return false
	}

	delete(session.symbols)
	delete(session.image)
	session.image = image
	session.symbols = loader.elf_symbols(image)
	if session.program_path != "" {
		// Another program than the one named on the command line.
		session.disk_path, session.input = "", ""
	}
	delete(session.program_path)
	session.program_path = strings.clone(path)
	session.program_name = filepath.base(session.program_path)
	source_destroy(&session.source)
	session.source, session.has_source = source_load(path)
	session_reset(session)
	return true
}

session_destroy :: proc(session: ^Session) {
	rv.machine_destroy(&session.machine)
	delete(session.symbols)
	delete(session.image)
	delete(session.access_trail)
	delete(session.timeline)
	delete(session.code_starts)
	delete(session.breakpoints)
	delete(session.program_path)
	last_writes_destroy(&session.last_writes)
	source_destroy(&session.source)
}

// Reset: a fresh machine with the program loaded, PC at the first
// instruction, empty undo history.
session_reset :: proc(session: ^Session) {
	rv.machine_destroy(&session.machine)
	session.machine = rv.machine_create(rv.RAM_SIZE_DEFAULT, rv.HISTORY_CAPACITY_DEFAULT)
	session.clint = devices.clint_attach(&session.machine)
	session.plic = devices.plic_attach(&session.machine.bus)
	session.uart = devices.uart_attach(&session.machine.bus)
	devices.plic_connect_uart(session.plic, session.uart)
	// The disk: rvdbg --disk, or a lesson's image ("# Disk:
	// disks/31_virtio_disk.img", beside the lesson's .elf), as rvemu
	// --disk does. The device copies it, so every reset starts from the
	// disk as the file has it.
	disk: []u8
	if session.disk_path != "" {
		disk, _ = read_program(session.disk_path)
	} else if name := lesson_header(session, "Disk"); name != "" {
		path, _ := filepath.join({filepath.dir(session.program_path), name}, context.temp_allocator)
		disk, _ = read_program(path)
	}
	session.virtio = devices.virtio_attach(&session.machine.bus, disk)
	delete(disk)
	devices.plic_connect_virtio(session.plic, session.virtio)
	// session_open checked that the program loads, so it loads again here.
	session.program, _ = loader.load_program(&session.machine, session.image)
	code_starts_build(session)
	// What is typed for the program: rvdbg --input, or a lesson's
	// "# Input:" line; it arrives once the program listens (uart.odin).
	input := session.input if session.input != "" else lesson_header(session, "Input")
	if input != "" {
		devices.uart_input(session.uart, transmute([]u8)input)
		rv.machine_update_interrupts(&session.machine)
	}
	session.stopped = nil
	session.exited = nil
	session.last_step = nil
	session.last_access = {}
	clear(&session.access_trail)
	clear(&session.timeline)
	session.timeline_dropped = 0
	session.running = false
	session.run_steps = 0
	session.run_stop = .None
	session.fast_steps = 0
	last_writes_clear(&session.last_writes)
	session_update_preview(session)
}

// Bytes typed into the Console tab: into the UART, as rvemu --console
// does (they arrive once the program listens; uart.odin). They are the
// world outside the machine, so stepping back doesn't take them back
// (the program reads them again on the way forward); Reset does.
session_type :: proc(session: ^Session, bytes: []u8) {
	if session.uart == nil || len(bytes) == 0 {
		return
	}
	devices.uart_input(session.uart, bytes)
	rv.machine_update_interrupts(&session.machine) // the UART may raise its line
	if !session.running {
		session_update_preview(session) // the next step may now take an interrupt
	}
}

// Next: run one instruction.
session_next :: proc(session: ^Session) {
	if session.stopped != nil || session.exited != nil || session.running {
		return
	}
	session.run_stop = .None
	access := next_memory_access(session)
	pc := session.machine.cpu.pc
	peek, _ := rv.machine_peek_instruction(&session.machine, pc)
	inputs := step_inputs_capture(session, peek.instruction)
	// Named before the step: a store to LCR can change what offset 0 is.
	device_register := ""
	if access.kind == .Store {
		device_register = device_register_name(session, access.address)
	}
	result := rv.machine_step(&session.machine)
	if trap, has_trap := result.?; has_trap {
		// Nothing changed, so the step before stays the latest change.
		session.stopped = trap
		session_update_preview(session)
		return
	}
	session.last_step = session.machine.cpu.debug_undo
	timeline_record(session, pc, peek, inputs)
	entry := &session.timeline[len(session.timeline) - 1]
	last_writes_record(session, session.timeline_dropped + len(session.timeline), entry.record, device_register, &entry.writes)
	append(&session.access_trail, session.last_access)
	timeline_trim(session)
	if access.kind != .None {
		session.last_access = access
	}
	session.exited = rv.machine_host_exit(&session.machine)
	session_update_preview(session)
}

// Prev: undo one instruction. A trap changes nothing, so if the program
// had stopped, Prev also clears the stop and steps back to the
// instruction before it.
session_prev :: proc(session: ^Session) {
	if session.running {
		return
	}
	session.run_stop = .None
	session.stopped = nil
	session.exited = nil
	session.last_step = nil
	defer session_update_preview(session)
	if !rv.machine_step_back(&session.machine) {
		return
	}
	if len(session.access_trail) > 0 {
		session.last_access = pop(&session.access_trail)
	}
	if len(session.timeline) > 0 {
		undone := pop(&session.timeline)
		last_writes_undo(session, undone.writes)
	} else if session.timeline_dropped > 0 {
		// A step that ran fast (run.odin): the history has it, the
		// timeline doesn't.
		session.timeline_dropped -= 1
		session.fast_steps = max(session.fast_steps - 1, 0)
	}
	// The machine is now as the step before left it, so show what that
	// step changed, exactly as right after it ran.
	if len(session.timeline) > 0 {
		session.last_step = session.timeline[len(session.timeline) - 1].record
	}
}

// Steps dropped at a time once the timeline is full: removing from the
// front of an array moves everything after it, so do it rarely.
TIMELINE_TRIM_CHUNK :: 4096

// Keeps `timeline` and `access_trail` from growing for ever on a long
// run. The undo history keeps only its newest steps, so entries older
// than that can't be stepped back to; once there are a chunk more of them
// than the history holds, the oldest chunk goes. (The Stack tab works out
// frames from the timeline, so a frame made that long ago loses its
// heading; its words are still shown.)
@(private)
timeline_trim :: proc(session: ^Session) {
	limit := len(session.machine.debug_history.records) + TIMELINE_TRIM_CHUNK
	if len(session.timeline) <= limit {
		return
	}
	remove_range(&session.timeline, 0, TIMELINE_TRIM_CHUNK)
	remove_range(&session.access_trail, 0, min(TIMELINE_TRIM_CHUNK, len(session.access_trail)))
	session.timeline_dropped += TIMELINE_TRIM_CHUNK
	session.fast_steps = 0 // the steps after them are gone from the list
}

// Works out exactly what Next will do, so the Encoding panel and Steps view can show
// every stage of the instruction (results included) before it runs: the
// instruction is run and then undone straight away. Called after every
// Reset, Next and Prev.
//
// Skipped when the program has ended. When the undo history is full, the
// step would push its oldest record out: that one is saved first and put
// back after the undo.
session_update_preview :: proc(session: ^Session) {
	session.preview = nil
	if session.stopped != nil || session.exited != nil {
		return
	}
	machine := &session.machine
	pc := machine.cpu.pc
	peek, fetched := rv.machine_peek_instruction(machine, pc)
	if !fetched {
		return
	}
	inputs := step_inputs_capture(session, peek.instruction)
	oldest := rv.history_save_oldest(&machine.debug_history)
	defer rv.history_restore_oldest(&machine.debug_history, oldest)
	if trap, stops := rv.machine_step(machine).?; stops {
		// No handler: the step changed nothing, so there is nothing to undo.
		session.preview = Timeline_Entry {
			pc          = pc,
			instruction = peek.instruction,
			raw         = peek.raw,
			next_pc     = pc,
			trap        = trap,
			path        = machine.cpu.debug_path, // as far as it got: the trap with no handler
			inputs      = inputs,
			stops       = true,
		}
		return
	}
	session.preview = timeline_entry_make(session, pc, peek, inputs)
	rv.machine_step_back(machine)
}

// The program's code: [start, end).
session_code_range :: proc(session: ^Session) -> (start: u64, end: u64) {
	return session.program.code_start, session.program.code_end
}

// Works out where each instruction in the code starts, into
// session.code_starts. Instructions are 2 or 4 bytes (the C extension),
// each one's low 2 bits saying which, so the listing walks the code from
// its start rather than counting in 4s. `sync`, if it is in the code, is
// made one of the starts: data inside code can put the walk out of step,
// and the pc's line must be there (the Disassembly tab asks again with
// the pc when it isn't).
code_starts_build :: proc(session: ^Session, sync: u64 = 0) {
	clear(&session.code_starts)
	start, end := session_code_range(session)
	for address := start; address + 2 <= end; {
		append(&session.code_starts, address)
		low, _ := rv.machine_peek(&session.machine, address, 2)
		next := address + rv.instruction_size(u32(low))
		if address < sync && sync < next {
			next = sync // back in step with the pc
		}
		address = next
	}
}

// The index of `address` in session.code_starts, if an instruction starts
// there (a binary search: they are in order).
code_start_index :: proc(session: ^Session, address: u64) -> (index: int, found: bool) {
	low, high := 0, len(session.code_starts)
	for low < high {
		middle := (low + high) / 2
		if session.code_starts[middle] < address {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low, low < len(session.code_starts) && session.code_starts[low] == address
}

// A line of the lesson's header: for "Input", the text after "# Input: "
// (what is typed for it); for "Disk", its disk image. "" if the header
// has no such line. Only the header (the comment lines at the top) is
// looked at.
lesson_header :: proc(session: ^Session, key: string) -> string {
	if !session.has_source {
		return ""
	}
	for line in session.source.lines {
		if !strings.has_prefix(line, "#") {
			break // past the header
		}
		prefix := fmt.tprintf("# %s: ", key)
		if strings.has_prefix(line, prefix) {
			return line[len(prefix):]
		}
	}
	return ""
}

