package rvemu

import "core:os"
import rv "../core"
import devices "../devices"

// The program's console: what it sends to the UART is written to stdout.

// Steps between writes to stdout, so a long-running program's output
// appears while it runs rather than only at the end.
CONSOLE_FLUSH_STEPS :: u64(100_000)

// Runs like rv.machine_run (0 = no step limit), writing the UART's new
// output to stdout every CONSOLE_FLUSH_STEPS steps (every step with a
// trace) and at the end. With `trace`, prints a line per step
// (print_trace_line).
run_with_console :: proc(machine: ^rv.Machine, uart: ^devices.Uart, max_steps: u64, trace: bool) -> rv.Run_Result {
	written := 0
	total: u64 = 0
	for {
		// With a trace, after every step, so the program's output shows up
		// next to the trace line of the store that sent it.
		chunk := CONSOLE_FLUSH_STEPS if !trace else 1
		if max_steps != 0 {
			chunk = min(chunk, max_steps - total)
		}
		result: rv.Run_Result
		if trace {
			// The instruction is read before the step, through the page
			// table as it is now: the step may change the level or satp
			// (mret, a trap, csrw satp), and then the pc could mean
			// another address.
			pc := machine.cpu.pc
			instruction, _ := rv.machine_peek_instruction(machine, pc)
			result = rv.machine_run(machine, chunk)
			print_trace_line(machine, pc, instruction, step_result(result))
		} else {
			result = rv.machine_run(machine, chunk)
		}
		total += result.steps
		written = write_console(uart, written)
		if result.reason != .Step_Limit || (max_steps != 0 && total >= max_steps) {
			result.steps = total
			return result
		}
	}
}

// What a one-step run did, as the step's own result: the trap that stopped
// it, or nil (it went on, or the program exited through tohost).
@(private = "file")
step_result :: proc(result: rv.Run_Result) -> rv.Step_Result {
	if result.reason == .Trap || result.reason == .Breakpoint {
		return result.trap
	}
	return nil
}

// Writes the output after the first `written` bytes; returns the new count.
@(private = "file")
write_console :: proc(uart: ^devices.Uart, written: int) -> int {
	if uart == nil || len(uart.output) <= written {
		return written
	}
	os.write(os.stdout, uart.output[written:])
	return len(uart.output)
}
