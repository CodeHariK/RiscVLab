package rvemu

import "core:fmt"
import rv "../core"
import disasm "../disasm"

// Per-instruction trace (--trace). One line per instruction:
//
//   <pc>  <bits>  <disassembly>                  [<reg> <- <value>]
//
// A trap taken into a handler prints "trap <cause> -> handler <address>".
// An interrupt is taken before the instruction at the pc runs, so its line
// says so: "interrupt <cause> before this instruction -> handler <address>"
// (the instruction runs after the handler's mret).
// Called by run_with_console after each step, with the instruction read
// before it. Written to stderr, like the report:
// stdout is the program's output.
//
// Which line a step gets, in the order checked below:
//   - it stopped the machine (a trap with no handler): the trap and its value;
//   - it took a trap or interrupt into a handler: where the handler is;
//   - otherwise: the register it wrote, if any.
print_trace_line :: proc(machine: ^rv.Machine, pc: u64, instruction: u32, result: rv.Step_Result) {
	buffer: [disasm.BUFFER_SIZE]u8
	text := disasm.disassemble(buffer[:], pc, instruction)
	// A compressed instruction is 2 bytes: 4 hex digits, padded so the
	// columns stay lined up.
	bits := fmt.tprintf("%04x    ", instruction & 0xFFFF) if rv.instruction_size(instruction) == 2 else fmt.tprintf("%08x", instruction)

	if trap, has_trap := result.?; has_trap {
		if rv.trap_is_interrupt(trap.cause) {
			fmt.eprintfln("%016x  %s  %-28s interrupt %v before this instruction, no handler", pc, bits, text, trap.cause)
			return
		}
		fmt.eprintfln("%016x  %s  %-28s trap %v value=%016x", pc, bits, text, trap.cause, trap.value)
		return
	}

	if trap, took_trap := machine.debug_last_trap.?; took_trap {
		if rv.trap_is_interrupt(trap.cause) {
			fmt.eprintfln(
				"%016x  %s  %-28s interrupt %v before this instruction -> handler %016x",
				pc, bits,
				text,
				trap.cause,
				machine.cpu.pc,
			)
			return
		}
		fmt.eprintfln(
			"%016x  %s  %-28s trap %v value=%x -> handler %016x",
			pc, bits,
			text,
			trap.cause,
			trap.value,
			machine.cpu.pc,
		)
		return
	}

	write := machine.cpu.debug_last_write
	if write.valid {
		fmt.eprintfln("%016x  %s  %-28s %s <- %016x", pc, bits, text, disasm.register_name(write.index), write.value)
	} else {
		fmt.eprintfln("%016x  %s  %s", pc, bits, text)
	}
}
