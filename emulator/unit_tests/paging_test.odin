package rv_unit_tests

import "core:testing"
import rv "../core"

// Unit tests for paging's switches and instruction (core/paging.odin,
// csr.odin): who may run SFENCE.VMA and touch satp, and mstatus.TVM.
// The page walk itself comes next.

@(private = "file")
SFENCE_VMA :: u32(0x1200_0073) // sfence.vma zero, zero: forget every translation
@(private = "file")
SFENCE_VMA_A0_A1 :: u32(0x12b5_0073) // sfence.vma a0, a1: one address, one address space

// A machine whose first instruction is `instruction`, running in `mode`
// (set directly, as a fixture), with a trap handler.
@(private = "file")
machine_running :: proc(mode: rv.Privilege, instruction: u32) -> rv.Machine {
	machine := rv.machine_create(64 * 1024, 16)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(instruction))
	machine.cpu.csr.mtvec = rv.RAM_BASE + 0x800
	machine.cpu.privilege = mode
	return machine
}

@(test)
sfence_vma_runs_in_machine_and_supervisor_mode :: proc(t: ^testing.T) {
	// No TLB yet, so there is nothing to forget: it just runs on.
	for mode in ([2]rv.Privilege{.Machine, .Supervisor}) {
		machine := machine_running(mode, SFENCE_VMA)
		defer rv.machine_destroy(&machine)
		testing.expect(t, rv.machine_step(&machine) == nil)
		testing.expect_value(t, machine.cpu.pc, rv.RAM_BASE + 4)
		testing.expect_value(t, machine.cpu.csr.mcause, 0)
	}
	// rs1 and rs2 name one address and one address space: still legal.
	machine := machine_running(.Supervisor, SFENCE_VMA_A0_A1)
	defer rv.machine_destroy(&machine)
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.pc, rv.RAM_BASE + 4)
}

@(test)
sfence_vma_is_illegal_in_user_mode :: proc(t: ^testing.T) {
	// Page tables are the kernel's business.
	machine := machine_running(.User, SFENCE_VMA)
	defer rv.machine_destroy(&machine)
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Illegal_Instruction))
	testing.expect_value(t, machine.cpu.csr.mtval, u64(SFENCE_VMA))
}

@(test)
tvm_makes_sfence_vma_and_satp_illegal_in_supervisor_mode :: proc(t: ^testing.T) {
	// mstatus.TVM ("trap virtual memory"): machine mode, e.g. a
	// hypervisor, wants to see every page-table change.
	machine := machine_running(.Supervisor, SFENCE_VMA)
	defer rv.machine_destroy(&machine)
	machine.cpu.csr.mstatus |= rv.MSTATUS_TVM
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Illegal_Instruction))

	// satp too, read or write: csr_allowed says no in supervisor mode...
	cpu := &machine.cpu
	cpu.privilege = .Supervisor
	testing.expect(t, !rv.csr_allowed(cpu, rv.CSR_SATP))
	// ...but not in machine mode, and not without TVM.
	cpu.privilege = .Machine
	testing.expect(t, rv.csr_allowed(cpu, rv.CSR_SATP))
	cpu.privilege = .Supervisor
	cpu.csr.mstatus &= ~rv.MSTATUS_TVM
	testing.expect(t, rv.csr_allowed(cpu, rv.CSR_SATP))
}

@(test)
supervisor_mode_sets_sum_and_mxr_through_sstatus :: proc(t: ^testing.T) {
	// SUM and MXR are the kernel's own switches: sstatus reaches them.
	// TVM isn't: it is machine mode's.
	cpu: rv.Cpu
	cpu.csr.mstatus = rv.MSTATUS_RESET
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SSTATUS, rv.MSTATUS_SUM | rv.MSTATUS_MXR | rv.MSTATUS_TVM))
	testing.expect_value(t, cpu.csr.mstatus, rv.MSTATUS_RESET | rv.MSTATUS_SUM | rv.MSTATUS_MXR)
}
