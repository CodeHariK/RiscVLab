package rv

// The whole emulated computer: one hart, the bus it is wired to, and the
// undo history used for stepping backwards.
//
// This file is the core's public API for front ends (the command-line
// runner, the debugger UI). Nothing in the core reads files or prints,
// so the same core can later be compiled to WebAssembly.
Machine :: struct {
	cpu:           Cpu,
	bus:           Bus,
	debug_history: History,
	// The trap the last step took into a handler, if any (for traces and
	// the debugger; the step itself reports success). Set only when
	// DEBUG_RECORD_STEPS is on.
	debug_last_trap: Maybe(Trap),
	// Address of the program's `tohost` variable, if it has one (set by
	// loader.load_program). See machine_host_exit.
	tohost:        Maybe(u64),
}

// Why `machine_run` returned.
Stop_Reason :: enum {
	// EBREAK: the normal way for a test program to finish.
	Breakpoint,
	// Any other trap while no handler is set up (mtvec's base is 0).
	Trap,
	// The step limit was reached (guards against endless loops).
	Step_Limit,
	// The program wrote an exit request to `tohost` (riscv-tests do this).
	Host_Exit,
}

Run_Result :: struct {
	reason:    Stop_Reason,
	trap:      Trap,
	steps:     u64,
	// For Host_Exit: the program's exit code (0 = success).
	exit_code: u64,
}

// Called after every step by `machine_run`, e.g. to print a trace line.
// `pc` is where the instruction was; `result` is what it did.
Step_Observer :: #type proc(machine: ^Machine, pc: u64, result: Step_Result)

// Creates a machine with `ram_size` bytes of zeroed RAM and the PC at
// RAM_BASE. `history_capacity` is how many steps can be undone (0 = none).
machine_create :: proc(ram_size: u64, history_capacity: int) -> Machine {
	machine := Machine {
		bus           = bus_create(ram_size),
		debug_history = history_create(history_capacity),
	}
	machine.cpu.pc = RAM_BASE
	machine.cpu.privilege = .Machine
	machine.cpu.csr.mstatus = MSTATUS_RESET
	machine.cpu.csr.stimecmp = STIMECMP_RESET
	return machine
}

machine_destroy :: proc(machine: ^Machine) {
	history_destroy(&machine.debug_history)
	bus_destroy(&machine.bus)
}

// Runs one instruction and records how to undo it.
//
// First, at the instruction boundary: if an interrupt is pending and
// enabled (interrupts.odin), it is taken instead, and the instruction at
// the pc doesn't run (it runs after the handler's mret).
//
// If the instruction traps and a handler is set up (mtvec's base != 0),
// the trap is taken: the hart jumps to the handler, `debug_last_trap` is
// set and the step counts as done (nil). If there is no handler, nothing is
// recorded and the trap is returned: the machine stops. Nothing changed,
// except that with paging the fetch may have set A in its page's entry
// (pte_mark, paging.odin): that stays, as on real hardware, since the
// fetch did happen.
//
// Every step that is done moves mcycle, and so the step clock, on by one
// (step_clock); minstret counts only the instructions that completed.
machine_step :: proc(machine: ^Machine) -> Step_Result {
	cpu := &machine.cpu
	when DEBUG_RECORD_STEPS {
		cpu.debug_undo = Undo_Record {
			pc        = cpu.pc,
			minstret  = cpu.csr.minstret,
			mcycle    = cpu.csr.mcycle,
			privilege = cpu.privilege,
		}
		cpu.debug_path = {}
		step_path_push(cpu, .Machine_Step)
	}
	when DEBUG_RECORD_STEPS {
		machine.debug_last_trap = nil
	}
	machine.bus.device_accessed = false

	if step_clock(cpu) >= cpu.interrupts_change_at {
		machine_update_interrupts(machine) // an alarm time has come
	}
	result: Step_Result
	// Interrupts both pending (mip) and enabled (mie). The common case,
	// none, costs one test.
	cause, take := Trap_Cause{}, false
	if cpu.csr.mip & cpu.csr.mie != 0 {
		cause, take = interrupt_to_take(cpu)
	}
	if take {
		when DEBUG_RECORD_STEPS {
			cpu.debug_last_write = {}
		}
		result = trap_make(cause, 0) // mtval is 0 for interrupts
	} else {
		result = cpu_step(cpu, &machine.bus)
	}
	when DEBUG_RECORD_STEPS {
		if machine.bus.device_accessed {
			touch := machine.bus.debug_touched
			cpu.debug_undo.device_changed = true
			cpu.debug_undo.device_index = u8(touch.index)
			cpu.debug_undo.device_state = touch.state
		}
	}
	if trap, has_trap := result.?; has_trap {
		target := trap_target(cpu, trap) // machine, or supervisor if delegated
		if !trap_has_handler(cpu, target) {
			return result
		}
		when DEBUG_RECORD_STEPS {
			cpu.debug_undo.trap_taken = true
			cpu.debug_undo.trap_mstatus = cpu.csr.mstatus
			if target == .Supervisor {
				cpu.debug_undo.trap_to_supervisor = true
				cpu.debug_undo.trap_epc = cpu.csr.sepc
				cpu.debug_undo.trap_cause = cpu.csr.scause
				cpu.debug_undo.trap_tval = cpu.csr.stval
			} else {
				cpu.debug_undo.trap_epc = cpu.csr.mepc
				cpu.debug_undo.trap_cause = cpu.csr.mcause
				cpu.debug_undo.trap_tval = cpu.csr.mtval
			}
		}
		trap_enter(cpu, trap, target)
		when DEBUG_RECORD_STEPS {
			machine.debug_last_trap = trap
		}
		// A trap or interrupt taken into a handler is a step too, and
		// takes a cycle. cpu_step only counts instructions that completed
		// (an interrupt doesn't even reach it), so this step's cycle is
		// counted here; minstret isn't, since nothing retired.
		cpu.csr.mcycle += 1
	}

	when DEBUG_RECORD_STEPS {
		if history_is_enabled(&machine.debug_history) {
			history_push(&machine.debug_history, cpu.debug_undo)
		}
	}
	// Look again if a device register was used, or an alarm time came
	// (a CSR write that moved the supervisor timer set it to 0). (mie
	// and mstatus.MIE don't change mip: they are checked when the
	// interrupt is about to be taken, above.)
	if machine.bus.device_accessed || step_clock(cpu) >= cpu.interrupts_change_at {
		machine_update_interrupts(machine)
	}
	return nil
}

// Sets mip's wired bits to what drives them now, and notes when to look
// again: the machine bits from the devices, and STIP from the supervisor
// timer when Sstc is on. They are never stored for undo: they follow from
// the devices' state, the CSRs and the step clock, so they are worked out
// again whenever one changes. The software bits (mip_software_bits; csrw
// mip, and undo restores them like any CSR write) are kept: the mirror of
// a csrw mip (csr_write), which keeps the wired bits (docs: mie mip).
machine_update_interrupts :: proc(machine: ^Machine) {
	cpu := &machine.cpu
	now := step_clock(cpu)
	lines, changes_at := bus_interrupt_lines(&machine.bus, now)
	_, stip, timer_changes_at := supervisor_timer(cpu, now)
	if stip {
		lines |= MIP_STIP
	}
	changes_at = min(changes_at, timer_changes_at)
	written_seip := MIP_SEIP if cpu.csr.seip_written else 0
	cpu.csr.mip = (cpu.csr.mip & mip_software_bits(cpu)) | written_seip | lines
	cpu.interrupts_change_at = changes_at
}

// Undoes the most recent recorded step. Returns false when there is
// nothing left to undo (start of the program, or history full and wrapped).
machine_step_back :: proc(machine: ^Machine) -> bool {
	record, ok := history_pop(&machine.debug_history)
	if !ok {
		return false
	}
	if record.device_changed {
		// A device puts back its own state: writing the old value to a
		// register would act on it again (send another byte).
		device := &machine.bus.devices[record.device_index]
		if device.restore != nil {
			device.restore(device.data, record.device_state)
		}
	} else if record.memory_changed {
		bus_store(&machine.bus, record.memory_address, record.memory_size, record.memory_old, step_clock(&machine.cpu))
	}
	// Page-table entries the walks marked: newest first, after the store
	// above (which came after them), so the oldest value is what's left.
	for i := int(record.pte_changes) - 1; i >= 0; i -= 1 {
		bytes, _ := bus_ram_slice(&machine.bus, record.pte_address[i], 8)
		(^u64)(raw_data(bytes))^ = record.pte_old[i]
	}
	if record.register_changed {
		machine.cpu.regs[record.register_index] = record.register_old
	}
	if record.csr_changed {
		// Restore the exact old value (no WARL fix-ups on the way back).
		csr_restore(&machine.cpu, record.csr_address, record.csr_old)
	}
	if record.reservation_changed {
		machine.cpu.reservation = record.reservation_old
	}
	if record.trap_taken {
		csr := &machine.cpu.csr
		csr.mstatus = record.trap_mstatus
		if record.trap_to_supervisor {
			csr.sepc, csr.scause, csr.stval = record.trap_epc, record.trap_cause, record.trap_tval
		} else {
			csr.mepc, csr.mcause, csr.mtval = record.trap_epc, record.trap_cause, record.trap_tval
		}
	}
	machine.cpu.pc = record.pc
	machine.cpu.csr.minstret = record.minstret
	machine.cpu.csr.mcycle = record.mcycle
	machine.cpu.step_clock_offset -= record.clock_jump
	machine.cpu.privilege = record.privilege
	machine.cpu.debug_last_write = {}
	machine.debug_last_trap = nil
	// The step's walks may have set A / D bits that undo just cleared,
	// and its CSR write may have changed satp: done again, the step must
	// walk again (tlb.odin).
	tlb_flush(&machine.cpu)
	machine_update_interrupts(machine)
	return true
}

// Runs until a trap or until `max_steps` (0 = no limit), calling
// `observer` (if given) after each step.
machine_run :: proc(machine: ^Machine, max_steps: u64, observer: Step_Observer = nil) -> Run_Result {
	steps: u64 = 0
	for max_steps == 0 || steps < max_steps {
		pc := machine.cpu.pc
		result := machine_step(machine)
		steps += 1

		if observer != nil {
			observer(machine, pc, result)
		}

		if trap, has_trap := result.?; has_trap {
			reason := Stop_Reason.Breakpoint if trap.cause == .Breakpoint else Stop_Reason.Trap
			return Run_Result{reason = reason, trap = trap, steps = steps}
		}
		if exit_code, exited := machine_host_exit(machine).?; exited {
			return Run_Result{reason = .Host_Exit, steps = steps, exit_code = exit_code}
		}
	}
	return Run_Result{reason = .Step_Limit, steps = steps}
}

// The `tohost` exit convention ("HTIF", from the Spike simulator), used by
// riscv-tests: the program writes a value to its `tohost` variable to talk
// to the outside world. A value with bit 0 set means "exit", with the exit
// code in the remaining bits: 1 = exit code 0 (pass); (n << 1) | 1 = exit
// code n (riscv-tests: test n failed).
//
// Returns the exit code once the program has asked to exit, else nil.
machine_host_exit :: proc(machine: ^Machine) -> Maybe(u64) {
	address, has_tohost := machine.tohost.?
	if !has_tohost {
		return nil
	}
	value, _ := machine_peek(machine, address, 8)
	if value & 1 == 0 {
		return nil
	}
	return value >> 1
}

// Loads, stores and peeks as the machine sees memory and its devices
// now (at its step clock): for front ends and tests, which would
// otherwise pass step_clock(&machine.cpu) to the bus themselves. These aren't
// steps, so they aren't undone; but a load or store can change a device's
// interrupt lines (setting mtimecmp), so mip is worked out again after one.
machine_load :: proc(machine: ^Machine, address: u64, size: u64) -> (value: u64, ok: bool) {
	value, ok = bus_load(&machine.bus, address, size, step_clock(&machine.cpu))
	after_front_end_access(machine)
	return value, ok
}

machine_peek :: proc(machine: ^Machine, address: u64, size: u64) -> (value: u64, ok: bool) {
	return bus_peek(&machine.bus, address, size, step_clock(&machine.cpu))
}

// Where a fetch from `pc` would read now: `pc` itself, or with paging on
// (paging.odin) the page walk's answer. ok = false: the fetch would fault.
// No side effects (no A bit set); for the debugger.
machine_fetch_address :: proc(machine: ^Machine, pc: u64) -> (physical: u64, ok: bool) {
	if !fetch_paging_on(&machine.cpu) {
		return pc, true
	}
	translation, _, translated := translate(&machine.cpu, &machine.bus, pc, .Fetch)
	return translation.physical, translated
}

// An instruction as the hart would fetch it (machine_peek_instruction).
Instruction_Peek :: struct {
	// What the hart runs: a compressed one expanded to the 4-byte one it
	// stands for (rv64c.odin); 0 for an invalid compressed one.
	instruction: u32,
	// As stored in memory: 2 bytes (in the low half) or 4.
	raw:         u32,
	size:        u64, // 2 or 4
}

// The instruction at `pc` as the hart would fetch it now: through the
// page table when paging is on, so a virtual pc shows the right one; a
// 4-byte one starting 2 bytes before a page ends gets its second half
// through that page's own entry, as the fetch does. No side effects (no
// A bit set); for the debugger and --trace.
machine_peek_instruction :: proc(machine: ^Machine, pc: u64) -> (peek: Instruction_Peek, ok: bool) {
	physical := machine_fetch_address(machine, pc) or_return
	low := u32(machine_peek(machine, physical, 2) or_return)
	if low & 0b11 != 0b11 {
		full, _ := expand_compressed(low)
		return {instruction = full, raw = low, size = 2}, true
	}
	second := physical + 2
	if fetch_paging_on(&machine.cpu) && pc & 0xFFF == 0xFFE {
		second = machine_fetch_address(machine, pc + 2) or_return
	}
	high := u32(machine_peek(machine, second, 2) or_return)
	raw := low | high << 16
	return {instruction = raw, raw = raw, size = 4}, true
}

machine_store :: proc(machine: ^Machine, address: u64, size: u64, value: u64) -> bool {
	ok := bus_store(&machine.bus, address, size, value, step_clock(&machine.cpu))
	after_front_end_access(machine)
	// A front end (a test, the loader) may have written a page table:
	// its next steps should see it, without an sfence.vma.
	tlb_flush(&machine.cpu)
	return ok
}

// If the access reached a device: forget the touch (it belongs to no
// step) and look at the interrupt lines again.
@(private = "file")
after_front_end_access :: proc(machine: ^Machine) {
	if machine.bus.device_accessed {
		machine.bus.device_accessed = false
		machine_update_interrupts(machine)
	}
}
