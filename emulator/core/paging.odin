package rv

// Virtual memory (Sv39, docs: paging): satp says which page table turns
// supervisor and user mode's virtual addresses into physical ones. So far
// only the instruction that goes with it; the page walk, page faults and
// the A / D bits come next, and satp still holds only Bare mode
// (csr.odin).

// SFENCE.VMA rs1, rs2: "the page tables changed, forget what you
// remembered of them". R-type: funct7 0001001, funct3 000, rd 0, opcode
// SYSTEM; rs1 can name one virtual address and rs2 one address space
// (ASID), zero meaning all of them.
//
//   bits:  31..25    24..20  19..15  14..12  11..7   6..0
//          0001001   rs2     rs1     000     00000   1110011
SFENCE_VMA_MASK :: u32(0xFE00_7FFF) // all but rs1 and rs2
SFENCE_VMA_MATCH :: u32(0x1200_0073)

is_sfence_vma :: #force_inline proc(instruction: u32) -> bool {
	return instruction & SFENCE_VMA_MASK == SFENCE_VMA_MATCH
}

// Hardware keeps recent translations in a TLB (translation lookaside
// buffer), so it doesn't walk the page table on every access; after
// changing a page table the kernel must flush it with SFENCE.VMA. This
// hart has no TLB yet, so there is nothing to flush: only the rules about
// who may execute it. User mode may not, and supervisor mode may not
// while mstatus.TVM is set (machine mode, e.g. a hypervisor, wants to
// handle page-table changes itself).
exec_sfence_vma :: proc(cpu: ^Cpu, instruction: u32) -> Step_Result {
	when DEBUG_RECORD_STEPS {
		step_path_push(cpu, .Exec_Sfence_Vma)
	}

	if cpu.privilege == .User || (cpu.privilege == .Supervisor && cpu.csr.mstatus & MSTATUS_TVM != 0) {
		return illegal_instruction(instruction)
	}
	return nil
}
