package rvemu

import "core:os"
import "core:strings"
import rv "../core"
import devices "../devices"

// The program's console: what it sends to the UART is written to stdout.

// Steps between writes to stdout, so a long-running program's output
// appears while it runs rather than only at the end.
CONSOLE_FLUSH_STEPS :: u64(100_000)

// Runs like rv.machine_run (0 = no step limit), writing the UART's new
// output to stdout every CONSOLE_FLUSH_STEPS steps (every step with a
// trace) and at the end. With `trace`, prints a line per step
// (print_trace_line). With a live console (--console, live_console.odin),
// between chunks it types what came on stdin and waits out the time the
// program skipped with wfi; quit = true after Ctrl-A x. With `until`, the
// run ends once the program's output contains one of those texts: `seen`
// is the one it printed ("" if none).
run_with_console :: proc(
	machine: ^rv.Machine,
	uart: ^devices.Uart,
	max_steps: u64,
	trace: bool,
	live: ^Live_Console = nil,
	until: []string = nil,
) -> (
	run: rv.Run_Result,
	quit: bool,
	seen: string,
) {
	written := 0
	total: u64 = 0
	for {
		clock_before := rv.step_clock(&machine.cpu)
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
			peek, _ := rv.machine_peek_instruction(machine, pc)
			result = rv.machine_run(machine, chunk)
			print_trace_line(machine, pc, peek.raw, step_result(result))
		} else {
			result = rv.machine_run(machine, chunk)
		}
		total += result.steps
		before := written
		written = write_console(uart, written)
		for text in until {
			if output_contains(uart, before, text) {
				result.steps = total
				return result, false, text
			}
		}
		if result.reason != .Step_Limit || (max_steps != 0 && total >= max_steps) {
			result.steps = total
			return result, false, ""
		}
		if live != nil {
			// The clock moves a tick per step; anything more was skipped by
			// wfi (rv64i_system.odin), which the console waits out.
			moved := rv.step_clock(&machine.cpu) - clock_before
			idle := moved - result.steps if moved > result.steps else 0
			if live_console_poll(live, machine, uart, idle) {
				result.steps = total
				return result, true, ""
			}
		}
	}
}

// Whether `text` is in the output, looking only at what came after the
// first `from` bytes (and the end of what came before: the text may
// straddle two chunks).
@(private = "file")
output_contains :: proc(uart: ^devices.Uart, from: int, text: string) -> bool {
	if uart == nil {
		return false
	}
	start := max(0, from - len(text) + 1)
	return strings.contains(string(uart.output[start:]), text)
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
