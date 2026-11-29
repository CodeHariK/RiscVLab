package state

import rv "../../core"

// Which load or store the next instruction will do. Next records it
// (Session.last_access) so the Memory tab can stay on the data a program is
// working with; the Memory and Stack tabs colour it.

Memory_Access_Kind :: enum {
	None,
	Load,
	Store,
}

// `address` is where the bytes really are (physical). With paging on,
// the instruction names a virtual address (`virtual`), which the page walk
// turns into `address`; without paging the two are the same, and
// `virtual` is left 0.
Memory_Access :: struct {
	kind:    Memory_Access_Kind,
	address: u64,
	size:    u64,
	virtual: u64,
}

// The load or store the instruction at the PC is about to do, if any.
next_memory_access :: proc(session: ^Session) -> Memory_Access {
	cpu := &session.machine.cpu
	raw, ok := rv.machine_peek_instruction(&session.machine, cpu.pc)
	if !ok {
		return {}
	}
	instruction := u32(raw)
	base := rv.reg_read(cpu, rv.rs1(instruction))
	size := u64(1) << (rv.funct3(instruction) & 0b11)
	access: Memory_Access
	switch rv.opcode(instruction) {
	case rv.OPCODE_LOAD:
		access = {.Load, base + rv.imm_i(instruction), size, 0}
	case rv.OPCODE_STORE:
		access = {.Store, base + rv.imm_s(instruction), size, 0}
	case rv.OPCODE_AMO:
		// No offset; LR only reads, SC and the AMOs write.
		kind := Memory_Access_Kind.Load if rv.funct5(instruction) == rv.AMO_LR else .Store
		access = {kind, base, size, 0}
	case:
		return {}
	}
	// With paging on (or machine mode with mstatus.MPRV), that is a
	// virtual address: walk the page table (it only reads) to find the
	// physical one. If the walk faults, the step will too: keep the
	// virtual address to show.
	if rv.data_paging_on(cpu) && rv.access_privilege(cpu, .Load) != .Machine {
		kind := rv.Access_Kind.Load if access.kind == .Load else .Store
		if translation, _, translated := rv.translate(cpu, &session.machine.bus, access.address, kind); translated {
			access.virtual = access.address
			access.address = translation.physical
		}
	}
	return access
}
