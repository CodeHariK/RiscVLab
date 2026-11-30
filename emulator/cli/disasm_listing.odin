package rvemu

import "core:fmt"
import rv "../core"
import disasm "../disasm"
import loader "../loader"

// --disasm: prints every instruction in the program's code range as
//   <address> <bits> <disassembly>
// The format is what tests/compare_disasm.sh expects, so `make test` can
// diff it against objdump's listing of the same program.
print_disassembly :: proc(machine: ^rv.Machine, program: loader.Program) {
	buffer: [disasm.BUFFER_SIZE]u8
	// Instructions are 2 or 4 bytes (the C extension): each one's low 2
	// bits say which, so the listing walks them one by one.
	for pc := program.code_start; pc + 2 <= program.code_end; {
		raw, _ := rv.machine_peek(machine, pc, 4)
		instruction := u32(raw)
		size := rv.instruction_size(instruction)
		if pc + size > program.code_end {
			break
		}
		text := disasm.disassemble(buffer[:], pc, instruction)
		if size == 2 {
			fmt.printfln("%x %04x %s", pc, instruction & 0xFFFF, text)
		} else {
			fmt.printfln("%x %08x %s", pc, instruction, text)
		}
		pc += size
	}
}
