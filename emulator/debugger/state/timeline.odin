package state

import rv "../../core"

// The Steps view: one line for every step taken so far, newest last.
//
//   #12  80000014  blt t0,t1,8000000c     jumped to 0x8000000c
//   #13  8000000c  add a0,a0,t0           a0 <- 6
//
// Each Next adds an entry (unless the program stopped, which changes
// nothing); Prev removes the last one; Reset clears the list. Entries keep
// raw values, and the text is only built for the lines on screen.
//
// Besides what changed, each entry keeps what the instruction read just
// before it ran (Step_Inputs), so the detailed view (step_detail.odin) can
// show how it reached its result.

// What an instruction reads, captured just before it runs.
Step_Inputs :: struct {
	rs1_value:  u64,
	rs2_value:  u64,
	csr_value:  u64, // a CSR instruction's CSR, before it is written
	load_value: u64, // the bytes at a load's (or atomic's) address, before extension
	reservation: rv.Reservation, // the LR reservation, for explaining an SC
	using paging: Step_Paging,
}

// With paging on: where the step's fetch and load or store really go,
// and, if a page walk will fault, why. All zero when nothing is
// translated. Kept small (not the whole walk): there is an entry per step.
Step_Paging :: struct {
	fetch_physical:   u64, // the pc's physical address
	fetch_marks_a:    bool, // the fetch will set A: the record's first page-table change is the fetch's
	data_virtual:     u64, // a load's or store's address, as the instruction names it
	data_physical:    u64,
	walk_fault:       rv.Walk_Fault, // .None: no walk faults
	walk_fault_fetch: bool, // the fetch's walk faults (else the data access's)
	walk_fault_level: int, // the entry that said no: its level, address and value
	walk_fault_entry: u64,
	walk_fault_pte:   u64,
}

Timeline_Entry :: struct {
	pc:           u64,
	// What ran: a compressed instruction expanded to the 4-byte one it
	// stands for, so everything that reads its fields works the same.
	instruction:  u32,
	// As stored: 2 bytes (low half) or 4. For showing it (its c. name, its
	// bits) and its size.
	raw:          u32,
	next_pc:      u64, // where execution went: shows jumps and taken branches
	record:       rv.Undo_Record, // what changed (old values)
	trap:         Maybe(rv.Trap), // a trap taken into a handler
	path:         rv.Step_Path, // the emulator's functions the step went through (core/step_path.odin)
	register_new: u64, // new values, read right after the step
	memory_new:   u64,
	csr_new:      u64,
	using inputs: Step_Inputs,
	// Which step had last written what this one wrote (last_writes.odin),
	// to put back on Prev.
	writes:       Step_Writes,
	// Only in the Next preview: the instruction traps with no handler set
	// up (the base of mtvec, or of stvec for a delegated trap, is 0), so
	// running it stops the machine instead.
	stops:        bool,
}

// Reads what the instruction at `pc` is about to use.
step_inputs_capture :: proc(session: ^Session, instruction: u32) -> Step_Inputs {
	machine := &session.machine
	inputs := Step_Inputs {
		rs1_value = rv.reg_read(&machine.cpu, rv.rs1(instruction)),
		rs2_value = rv.reg_read(&machine.cpu, rv.rs2(instruction)),
		paging    = step_paging_capture(session),
	}
	switch rv.opcode(instruction) {
	case rv.OPCODE_SYSTEM:
		if rv.funct3(instruction) != 0 {
			inputs.csr_value, _ = rv.csr_read(&machine.cpu, rv.csr_address(instruction))
		}
	case rv.OPCODE_LOAD:
		address := inputs.rs1_value + rv.imm_i(instruction)
		size := u64(1) << (rv.funct3(instruction) & 0b11)
		inputs.load_value, _ = rv.machine_peek(machine, physical_or(inputs, address), size)
	case rv.OPCODE_AMO:
		size := u64(1) << (rv.funct3(instruction) & 0b11)
		inputs.load_value, _ = rv.machine_peek(machine, physical_or(inputs, inputs.rs1_value), size)
		inputs.reservation = machine.cpu.reservation
	}
	return inputs
}

// The data access's physical address if paging translated `virtual`,
// else `virtual` itself.
physical_or :: proc(inputs: Step_Inputs, virtual: u64) -> u64 {
	return inputs.data_physical if inputs.data_physical != 0 else virtual
}

// The walks the next step will make (rv.translate_traced: the hart's own,
// which only reads), before it runs: after it, a trap has changed the
// mode, and the reason a walk faulted is gone.
@(private = "file")
step_paging_capture :: proc(session: ^Session) -> (paging: Step_Paging) {
	machine := &session.machine
	cpu := &machine.cpu
	if rv.fetch_paging_on(cpu) {
		translation, _, ok, trace := rv.translate_traced(cpu, &machine.bus, cpu.pc, .Fetch)
		if !ok {
			walk_fault_note(&paging, trace, true)
			return // nothing else runs
		}
		paging.fetch_physical = translation.physical
		paging.fetch_marks_a = translation.pte & rv.PTE_A == 0
	}
	access := next_memory_access(session)
	if access.kind == .None || !rv.data_paging_on(cpu) || rv.access_privilege(cpu, .Load) == .Machine {
		return
	}
	// Without a walk, or when it fails, `address` is the instruction's own.
	virtual := access.virtual if access.virtual != 0 else access.address
	kind := rv.Access_Kind.Load if access.kind == .Load else .Store
	translation, _, ok, trace := rv.translate_traced(cpu, &machine.bus, virtual, kind)
	paging.data_virtual = virtual
	if !ok {
		walk_fault_note(&paging, trace, false)
		return
	}
	paging.data_physical = translation.physical
	return
}

// Keeps why a walk faults, and the entry that said no (none for an
// address outside the 39 bits: nothing was read).
@(private = "file")
walk_fault_note :: proc(paging: ^Step_Paging, trace: rv.Walk_Trace, fetch: bool) {
	paging.walk_fault = trace.fault
	paging.walk_fault_fetch = fetch
	if trace.count > 0 {
		last := trace.levels[trace.count - 1]
		paging.walk_fault_level = last.level
		paging.walk_fault_entry = last.pte_address
		paging.walk_fault_pte = last.pte
	}
}

// Adds the step that just ran from `pc`.
timeline_record :: proc(session: ^Session, pc: u64, peek: rv.Instruction_Peek, inputs: Step_Inputs) {
	append(&session.timeline, timeline_entry_make(session, pc, peek, inputs))
}

// The entry's instruction size: 2 for a compressed one, else 4.
entry_size :: proc(entry: Timeline_Entry) -> u64 {
	return rv.instruction_size(entry.raw)
}

// The entry for the step that just ran from `pc`: what it read (`inputs`,
// captured before it ran), what it changed and where it went.
timeline_entry_make :: proc(session: ^Session, pc: u64, peek: rv.Instruction_Peek, inputs: Step_Inputs) -> Timeline_Entry {
	machine := &session.machine
	record := machine.cpu.debug_undo
	entry := Timeline_Entry {
		pc          = pc,
		instruction = peek.instruction,
		raw         = peek.raw,
		next_pc     = machine.cpu.pc,
		record      = record,
		trap        = machine.debug_last_trap,
		path        = machine.cpu.debug_path,
		inputs      = inputs,
	}
	if record.register_changed {
		entry.register_new = machine.cpu.regs[record.register_index]
	}
	if record.memory_changed {
		entry.memory_new, _ = rv.machine_peek(machine, record.memory_address, record.memory_size)
	}
	if record.csr_changed {
		entry.csr_new, _ = rv.csr_read(&machine.cpu, record.csr_address)
	}
	return entry
}
