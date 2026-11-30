package rv_unit_tests

import "core:testing"
import rv "../core"
import devices "../devices"

// Unit tests for WFI (core/rv64i_system.odin wfi_skip_ahead): time counts
// steps, so a hart waiting for an interrupt jumps the clock forward to
// the next alarm instead of spinning; nothing pending is skipped, mcycle
// doesn't jump, and undo takes the jump back.
//
// The clock is the CLINT's mtime (one tick per step); the alarm is the
// supervisor timer's (Sstc, stimecmp), as xv6 uses it.

@(private = "file")
WFI :: u32(0x1050_0073)

// Supervisor mode, a CLINT, Sstc on, the alarm at time `alarm`, the
// timer interrupt enabled (mie.STIE), and a wfi at RAM_BASE.
@(private = "file")
machine_waiting :: proc(alarm: u64) -> rv.Machine {
	machine := rv.machine_create(64 * 1024, 16)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(WFI))
	devices.clint_attach(&machine)
	machine.cpu.csr.menvcfg = rv.MENVCFG_STCE
	rv.csr_write(&machine.cpu, rv.CSR_STIMECMP, alarm)
	machine.cpu.csr.mie = rv.MIP_STIP
	machine.cpu.privilege = .Supervisor
	return machine
}

@(test)
wfi_jumps_the_clock_to_the_alarm :: proc(t: ^testing.T) {
	machine := machine_waiting(1000)
	defer rv.machine_destroy(&machine)
	testing.expect(t, rv.machine_step(&machine) == nil)
	// One step, and the clock is at the alarm: STIP is pending, so the
	// next step takes the interrupt (if sstatus.SIE allows it).
	testing.expect_value(t, rv.step_clock(&machine.cpu), 1000)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_STIP, rv.MIP_STIP)
	// The cycles a real hart would sleep through aren't counted.
	testing.expect_value(t, machine.cpu.csr.mcycle, 1)
	testing.expect_value(t, machine.cpu.pc, rv.RAM_BASE + 4)
}

@(test)
wfi_doesnt_jump_when_an_interrupt_is_pending :: proc(t: ^testing.T) {
	// SSIP pending and enabled in mie: wfi wakes at once, so the clock
	// just ticks. Delegated to supervisor mode with sstatus.SIE off, so it
	// isn't taken before the wfi: it only stays pending (wfi wakes on it
	// whatever SIE says).
	machine := machine_waiting(1000)
	defer rv.machine_destroy(&machine)
	machine.cpu.csr.mideleg = rv.MIP_SSIP
	machine.cpu.csr.mie |= rv.MIP_SSIP
	machine.cpu.csr.mip |= rv.MIP_SSIP
	rv.machine_step(&machine)
	testing.expect_value(t, rv.step_clock(&machine.cpu), 1)
}

@(test)
wfi_doesnt_jump_when_no_alarm_is_set :: proc(t: ^testing.T) {
	// stimecmp all ones: no alarm, nothing to jump to (only a device
	// could wake the hart).
	machine := machine_waiting(max(u64))
	defer rv.machine_destroy(&machine)
	rv.machine_step(&machine)
	testing.expect_value(t, rv.step_clock(&machine.cpu), 1)
}

@(test)
wfi_right_before_the_alarm_doesnt_jump :: proc(t: ^testing.T) {
	// The alarm at time 1 comes with this step's own tick anyway.
	machine := machine_waiting(1)
	defer rv.machine_destroy(&machine)
	rv.machine_step(&machine)
	testing.expect_value(t, rv.step_clock(&machine.cpu), 1)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_STIP, rv.MIP_STIP)
}

@(test)
undo_takes_the_jump_back :: proc(t: ^testing.T) {
	machine := machine_waiting(1000)
	defer rv.machine_destroy(&machine)
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.debug_undo.clock_jump, 999)
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect_value(t, rv.step_clock(&machine.cpu), 0)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_STIP, 0) // the alarm hasn't come
	// Done again, it jumps again.
	rv.machine_step(&machine)
	testing.expect_value(t, rv.step_clock(&machine.cpu), 1000)
}
