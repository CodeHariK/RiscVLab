package rv

// FENCE and the SYSTEM opcode: ECALL, EBREAK and WFI here; MRET and SRET
// are in trap_return.odin, SFENCE.VMA in paging.odin, and the CSR
// instructions (also SYSTEM, with funct3 != 0) are in zicsr.odin.

ENCODING_ECALL :: u32(0x0000_0073)
ENCODING_EBREAK :: u32(0x0010_0073)
ENCODING_WFI :: u32(0x1050_0073)

// FENCE / FENCE.I. This emulator runs one hart and executes memory
// operations in order, so ordering fences have nothing to do.
exec_misc_mem :: proc(instruction: u32) -> Step_Result {
	switch funct3(instruction) {
	case 0b000, 0b001:
		return nil
	}
	return illegal_instruction(instruction)
}

// ECALL raises an environment-call trap (the system-call mechanism).
// EBREAK raises a breakpoint trap; test programs use it to stop.
// The ECALL cause says which privilege level made the call.
// funct3 != 0 selects a CSR instruction.
exec_system :: proc(cpu: ^Cpu, instruction: u32) -> Step_Result {
	when DEBUG_RECORD_STEPS {
		step_path_push(cpu, .Exec_System)
	}
	if funct3(instruction) != 0 {
		return exec_zicsr(cpu, instruction)
	}
	if is_sfence_vma(instruction) {
		return exec_sfence_vma(cpu, instruction) // paging.odin
	}
	switch instruction {
	case ENCODING_ECALL:
		return trap_make(ecall_cause(cpu.privilege), 0)
	case ENCODING_EBREAK:
		return trap_make(.Breakpoint, 0)
	case ENCODING_MRET:
		return exec_mret(cpu, instruction)
	case ENCODING_SRET:
		return exec_sret(cpu, instruction)
	case ENCODING_WFI:
		wfi_skip_ahead(cpu)
		return nil
	}
	return illegal_instruction(instruction)
}

// WFI, "wait for interrupt": the hart has nothing to do until one
// arrives. Time here counts steps (docs: emulator-time), so a real wait
// would never end; instead the clock jumps forward to the next time an
// interrupt line changes by itself (the CLINT's alarm, the supervisor
// timer: interrupts_change_at), less this step's own tick. The step
// after it then finds the interrupt pending, as if the hart had slept
// until then. xv6's scheduler runs wfi when no process is runnable, so
// an idle xv6 costs a few steps per timer tick instead of a million.
//
// No jump when an interrupt is already pending and enabled in mie (wfi
// wakes on those whatever mstatus.MIE says, and the step after it takes
// or skips it), or when nothing will change by itself (only a device
// can wake the hart: there is nothing to jump to). The jump moves the
// clock, not mcycle: the cycles a real hart would sleep through aren't
// counted. Undo takes the jump back (clock_jump in the undo record).
@(private = "file")
wfi_skip_ahead :: proc(cpu: ^Cpu) {
	if cpu.csr.mip & cpu.csr.mie != 0 {
		return
	}
	now := step_clock(cpu)
	wake := cpu.interrupts_change_at
	if wake == max(u64) || wake <= now + 1 {
		return // nothing coming, or it comes with the next step anyway
	}
	jump := wake - now - 1 // + this step's tick = wake
	cpu.step_clock_offset += jump
	when DEBUG_RECORD_STEPS {
		cpu.debug_undo.clock_jump = jump
	}
}
