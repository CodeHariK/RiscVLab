package tinyemu

import "core:fmt"
import "core:strings"
import m "../machine"

// --trace: a line per step, after it ran: pc, the instruction's bits and
// text, and what it changed.
//
//   80000000 02a00513 addi a0,zero,42             a0=0000002a
//   80000004 fea12e23 sw a0,-4(sp)                [81fffffc]=0000002a (4 bytes stored)
//   80000008 00000000 .word 0x00000000            trap scause=00000002 stval=00000000 -> 80000100
//   80000120 10200073 sret                        iret -> 8000000c kernel
//   80000028 10500073 wfi                         wfi: time +99988 -> 99999 (the next step: 100000)
//   8000002c --------                             trap scause=80000005 ... (an interrupt: nothing ran)
//
// With paging on, the physical address follows the virtual one, for the
// pc and for a store:
//
//   00400008 (80001008) fe512e23 sw t0,-4(sp)     [00401ffc -> 80109ffc]=00001234

trace_step :: proc(pc: u32) {
	effect := m.effect
	if !effect.fetched && !effect.trapped {
		return // nothing ran (pc wasn't in RAM) and nothing caught it
	}
	line := strings.builder_make(context.temp_allocator)
	if effect.fetched {
		buffer: [64]u8
		if effect.paged {
			fmt.sbprintf(&line, "%08x (%08x) ", pc, effect.fetch_pa)
		} else {
			fmt.sbprintf(&line, "%08x ", pc)
		}
		fmt.sbprintf(&line, "%08x %-29s", effect.inst, m.disassemble(buffer[:], pc, effect.inst))
	} else {
		fmt.sbprintf(&line, "%08x -------- %-29s", pc, "") // no instruction ran
	}
	if effect.rd != 0 {
		fmt.sbprintf(&line, " %s=%08x", m.REGISTER_NAMES[effect.rd], m.cpu.x[effect.rd])
	}
	if effect.store_size != 0 {
		// Only the bytes stored: 2 hex digits per byte.
		mask := u32(0xffff_ffff) >> (32 - 8 * effect.store_size)
		if effect.store_paged {
			fmt.sbprintf(&line, " [%08x -> %08x]=%0*x", effect.store_addr, effect.store_pa, int(2 * effect.store_size), effect.store_value & mask)
		} else {
			fmt.sbprintf(&line, " [%08x]=%0*x", effect.store_addr, int(2 * effect.store_size), effect.store_value & mask)
		}
	}
	if effect.waited != 0 {
		fmt.sbprintf(&line, " wfi: time +%d -> %d", effect.waited, m.cpu.time)
	}
	if effect.returned {
		mode := "kernel" if m.cpu.mode == .Kernel else "user"
		fmt.sbprintf(&line, " iret -> %08x %s", m.next_pc, mode)
	}
	if effect.trapped {
		fmt.sbprintf(&line, " trap scause=%08x stval=%08x -> %08x", m.csrs.scause, m.csrs.stval, m.cpu.pc)
	}
	fmt.eprintln(strings.trim_right_space(strings.to_string(line)))
	free_all(context.temp_allocator)
}
