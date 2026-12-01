package view

import "core:fmt"
import rv "../../core"
import state "../state"

// The status shown in the toolbar. All strings are allocated with the
// temp allocator, which is freed after each frame.

// One-line state of the program for the status row.
explain_status :: proc(session: ^state.Session) -> string {
	cpu := &session.machine.cpu
	if session.running {
		return fmt.tprintf("Running: %d steps so far (R or Esc stops).", session.run_steps)
	}
	if trap, stopped := session.stopped.?; stopped {
		if trap.cause == .Breakpoint {
			return fmt.tprintf(
				"Program finished (ebreak) after %d instructions. a0 = %s",
				cpu.csr.minstret,
				value_text(rv.reg_read(cpu, rv.REG_A0)),
			)
		}
		return fmt.tprintf("Stopped: %v (value 0x%x) at pc 0x%x", trap.cause, trap.value, cpu.pc)
	}
	if exit_code, exited := session.exited.?; exited {
		if exit_code == 0 {
			return fmt.tprintf("Program finished through tohost after %d instructions: exit code 0 (pass)", cpu.csr.minstret)
		}
		return fmt.tprintf("Program finished through tohost: exit code %s (riscv-tests: test %d failed)", value_text(u64(exit_code)), exit_code)
	}
	switch session.run_stop {
	case .Breakpoint:
		return fmt.tprintf("Stopped at the breakpoint at %s, after %d steps run fast.", state.symbol_place(session, cpu.pc), session.run_steps)
	case .User:
		return fmt.tprintf("Paused after %d steps run fast (%d instructions so far).", session.run_steps, cpu.csr.minstret)
	case .None, .Program:
	}
	if cpu.csr.minstret == 0 {
		return "Ready. Press Next (or the right arrow key) to run the first instruction, or Run (R) to run to a breakpoint (click a Disassembly line to set one)."
	}
	return fmt.tprintf("Paused after %d instructions.", cpu.csr.minstret)
}
