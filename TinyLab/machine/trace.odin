package machine

import "core:fmt"

// --trace: a line per instruction, after it ran: its pc, its bits, and
// what it changed.
//
//   80000000 02a00513 a0=0000002a          addi a0, zero, 42
//   80000004 fea12e23 [81fffffc]=0000002a  sw a0, -4(sp): 4 bytes stored
//   80000008 00100073                      ebreak: nothing changed
//
// (No disassembler here: `riscv64-elf-objdump -d program.elf` lists the
// same addresses with each instruction's name.)

trace_step :: proc(pc: u32) {
	if !effect.fetched {
		return // nothing ran (pc wasn't in RAM)
	}
	fmt.eprintf("%08x %08x", pc, effect.inst)
	if effect.rd != 0 {
		fmt.eprintf(" %s=%08x", REG_NAMES[effect.rd], cpu.x[effect.rd])
	}
	if effect.store_size != 0 {
		// Only the bytes stored: 2 hex digits per byte.
		mask := u32(0xffff_ffff) >> (32 - 8 * effect.store_size)
		fmt.eprintf(" [%08x]=%0*x", effect.store_addr, int(2 * effect.store_size), effect.store_value & mask)
	}
	fmt.eprintln()
}
