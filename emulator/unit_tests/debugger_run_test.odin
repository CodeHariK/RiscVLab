package rv_unit_tests

import "core:fmt"
import "core:os"
import "core:testing"
import rv "../core"
import state "../debugger/state"
import devices "../devices"

// Unit tests for the debugger's fast run (debugger/state/run.odin): Run
// stops before a breakpoint's instruction, steps off the one it starts
// at, stops when the program does; the step count, Prev and Next carry
// on across a run; the Steps tab is told how many steps ran fast.
//
// The program: four `addi a0, a0, 1`, then ebreak (the end), as a raw
// binary at RAM_BASE. a0 counts the instructions run.

@(private = "file")
ADDI_A0_1 :: u32(0x0015_0513) // addi a0, a0, 1
@(private = "file")
EBREAK :: u32(0x0010_0073)

// A debugger session on the program (written to a file: sessions open
// files), one file per test (they run at the same time).
@(private = "file")
session_on_counter :: proc(t: ^testing.T, name: string) -> (session: state.Session, ok: bool) {
	words := [?]u32{ADDI_A0_1, ADDI_A0_1, ADDI_A0_1, ADDI_A0_1, EBREAK}
	path := fmt.tprintf("/tmp/rvdbg_run_test_%s.bin", name)
	if os.write_entire_file(path, ([^]u8)(&words[0])[:size_of(words)]) != nil {
		testing.fail_now(t, "can't write the test program")
	}
	ok = state.session_open(&session, path)
	return
}

@(test)
run_stops_before_a_breakpoint :: proc(t: ^testing.T) {
	session, ok := session_on_counter(t, "stops")
	testing.expect(t, ok)
	defer state.session_destroy(&session)
	state.session_toggle_breakpoint(&session, rv.RAM_BASE + 8) // the third addi
	state.session_run_to_end(&session)

	testing.expect_value(t, session.run_stop, state.Run_Stop.Breakpoint)
	testing.expect_value(t, session.machine.cpu.pc, rv.RAM_BASE + 8)
	testing.expect_value(t, session.machine.cpu.regs[10], 2) // two ran, not the third
	testing.expect_value(t, state.session_step_count(&session), 2)
	// No timeline entries for them, but the Steps tab knows they ran fast.
	testing.expect_value(t, len(session.timeline), 0)
	testing.expect_value(t, session.fast_steps, 2)
	testing.expect(t, session.preview != nil) // Next's preview is back
}

@(test)
prev_and_next_carry_on_after_a_run :: proc(t: ^testing.T) {
	session, ok := session_on_counter(t, "carry")
	testing.expect(t, ok)
	defer state.session_destroy(&session)
	state.session_toggle_breakpoint(&session, rv.RAM_BASE + 8)
	state.session_run_to_end(&session)

	// Prev steps back through a step that ran fast (the core's history).
	state.session_prev(&session)
	testing.expect_value(t, session.machine.cpu.pc, rv.RAM_BASE + 4)
	testing.expect_value(t, session.machine.cpu.regs[10], 1)
	testing.expect_value(t, state.session_step_count(&session), 1)
	// Next: normal steps again, numbered on from there (steps 2 and 3,
	// both in the timeline; step 1 ran fast).
	state.session_next(&session)
	state.session_next(&session)
	testing.expect_value(t, state.session_step_count(&session), 3)
	testing.expect_value(t, len(session.timeline), 2)
	testing.expect_value(t, session.fast_steps, 1)
	testing.expect_value(t, session.machine.cpu.regs[10], 3)
}

@(test)
run_steps_off_its_breakpoint_and_stops_with_the_program :: proc(t: ^testing.T) {
	session, ok := session_on_counter(t, "off")
	testing.expect(t, ok)
	defer state.session_destroy(&session)
	state.session_toggle_breakpoint(&session, rv.RAM_BASE + 8)
	state.session_run_to_end(&session)
	// From the breakpoint, Run goes on (it doesn't stop where it starts)
	// to the ebreak: the program's end.
	state.session_run_to_end(&session)
	testing.expect_value(t, session.run_stop, state.Run_Stop.Program)
	testing.expect(t, session.stopped != nil)
	testing.expect_value(t, session.machine.cpu.regs[10], 4)
	testing.expect_value(t, state.session_step_count(&session), 4)
	// Nothing more to run.
	state.session_run_start(&session)
	testing.expect(t, !session.running)
}

@(test)
a_breakpoint_toggles :: proc(t: ^testing.T) {
	session, ok := session_on_counter(t, "toggle")
	testing.expect(t, ok)
	defer state.session_destroy(&session)
	state.session_toggle_breakpoint(&session, rv.RAM_BASE + 8)
	testing.expect(t, state.session_has_breakpoint(&session, rv.RAM_BASE + 8))
	state.session_toggle_breakpoint(&session, rv.RAM_BASE + 8)
	testing.expect(t, !state.session_has_breakpoint(&session, rv.RAM_BASE + 8))
	// With none, Run goes to the program's end.
	state.session_run_to_end(&session)
	testing.expect_value(t, session.machine.cpu.regs[10], 4)
}

@(test)
typed_bytes_go_to_the_uart_and_reset_drops_them :: proc(t: ^testing.T) {
	// The Console tab's typing (state.session_type): the bytes wait in the
	// UART until the program listens (this one never does); stepping
	// doesn't take them back, Reset does.
	session, ok := session_on_counter(t, "typing")
	testing.expect(t, ok)
	defer state.session_destroy(&session)
	state.session_type(&session, {'l', 's', '\r'})
	waiting, still_typed := devices.uart_waiting(session.uart)
	testing.expect_value(t, waiting + still_typed, 3)
	state.session_next(&session)
	state.session_prev(&session)
	waiting, still_typed = devices.uart_waiting(session.uart)
	testing.expect_value(t, waiting + still_typed, 3)
	state.session_reset(&session)
	waiting, still_typed = devices.uart_waiting(session.uart)
	testing.expect_value(t, waiting + still_typed, 0)
}
