package rv_unit_tests

import "core:testing"
import rv "../core"
import devices "../devices"

// Unit tests for the PLIC (devices/plic.odin): its registers, how a
// device's line becomes MEIP / SEIP, claim and complete, priorities and
// thresholds, and undo. As in uart_test.odin, most accesses come from
// outside the program (machine_load / machine_store); the undo test runs
// a real instruction.

// The registers used here, by address (docs: plic).
@(private = "file")
PRIORITY_UART :: rv.PLIC_BASE + 4 * devices.PLIC_SOURCE_UART
@(private = "file")
PENDING :: rv.PLIC_BASE + 0x1000
@(private = "file")
ENABLE_M :: rv.PLIC_BASE + 0x2000 // context 0: hart 0, machine mode
@(private = "file")
ENABLE_S :: rv.PLIC_BASE + 0x2080 // context 1: hart 0, supervisor mode
@(private = "file")
THRESHOLD_S :: rv.PLIC_BASE + 0x201000
@(private = "file")
CLAIM_S :: rv.PLIC_BASE + 0x201004
@(private = "file")
UART_IER :: rv.UART_BASE + 1

// A machine with a PLIC and a UART wired to source 10, as on QEMU.
@(private = "file")
machine_with_plic :: proc() -> (rv.Machine, ^devices.Plic, ^devices.Uart) {
	machine := rv.machine_create(64 * 1024, 16)
	plic := devices.plic_attach(&machine.bus)
	uart := devices.uart_attach(&machine.bus)
	devices.plic_connect_uart(plic, uart)
	return machine, plic, uart
}

// The UART raising its line: the THR-empty interrupt, turned on.
@(private = "file")
uart_line_high :: proc(machine: ^rv.Machine) {
	rv.machine_store(machine, UART_IER, 1, 0x02)
}

// Set up the way xv6 does (plicinit, plicinithart): UART priority 1,
// enabled for the supervisor context, threshold 0.
@(private = "file")
set_up_like_xv6 :: proc(machine: ^rv.Machine) {
	rv.machine_store(machine, PRIORITY_UART, 4, 1)
	rv.machine_store(machine, ENABLE_S, 4, 1 << devices.PLIC_SOURCE_UART)
	rv.machine_store(machine, THRESHOLD_S, 4, 0)
}

@(test)
registers_keep_what_they_can_hold :: proc(t: ^testing.T) {
	machine, _, _ := machine_with_plic()
	defer rv.machine_destroy(&machine)
	// Priorities keep 3 bits; source 0 doesn't exist (always 0).
	rv.machine_store(&machine, PRIORITY_UART, 4, 0xFF)
	value, _ := rv.machine_load(&machine, PRIORITY_UART, 4)
	testing.expect_value(t, value, 7)
	rv.machine_store(&machine, rv.PLIC_BASE, 4, 5)
	value, _ = rv.machine_load(&machine, rv.PLIC_BASE, 4)
	testing.expect_value(t, value, 0)
	// Enable bit 0 (source 0) can't be set; the threshold keeps 3 bits.
	rv.machine_store(&machine, ENABLE_S, 4, 0xFFFF_FFFF)
	value, _ = rv.machine_load(&machine, ENABLE_S, 4)
	testing.expect_value(t, value, 0xFFFF_FFFE)
	rv.machine_store(&machine, THRESHOLD_S, 4, 9)
	value, _ = rv.machine_load(&machine, THRESHOLD_S, 4)
	testing.expect_value(t, value, 1)
	// Only 4-byte accesses.
	_, ok := rv.machine_load(&machine, PRIORITY_UART, 1)
	testing.expect(t, !ok)
}

@(test)
a_device_line_becomes_seip :: proc(t: ^testing.T) {
	machine, _, _ := machine_with_plic()
	defer rv.machine_destroy(&machine)
	set_up_like_xv6(&machine)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, 0)

	uart_line_high(&machine)
	pending, _ := rv.machine_load(&machine, PENDING, 4)
	testing.expect_value(t, pending, 1 << 10) // source 10 is pending
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, rv.MIP_SEIP)
	// Not enabled for machine mode's context: no MEIP.
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_MEIP, 0)
}

@(test)
claim_takes_the_source_and_complete_gives_it_back :: proc(t: ^testing.T) {
	machine, _, _ := machine_with_plic()
	defer rv.machine_destroy(&machine)
	set_up_like_xv6(&machine)
	uart_line_high(&machine)

	// Peeking (the debugger) claims nothing.
	peeked, _ := rv.bus_peek(&machine.bus, CLAIM_S, 4, 0)
	testing.expect_value(t, peeked, 10)
	// Claim: source 10, now in service: not pending, so SEIP drops,
	// though the UART still holds its line high.
	claimed, _ := rv.machine_load(&machine, CLAIM_S, 4)
	testing.expect_value(t, claimed, 10)
	pending, _ := rv.machine_load(&machine, PENDING, 4)
	testing.expect_value(t, pending, 0)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, 0)
	again, _ := rv.machine_load(&machine, CLAIM_S, 4)
	testing.expect_value(t, again, 0) // nothing else to claim

	// Complete while the line is still high: pending again.
	rv.machine_store(&machine, CLAIM_S, 4, 10)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, rv.MIP_SEIP)

	// Handled properly this time: claim, read ISR (ends the UART's
	// THR-empty interrupt, so its line drops), complete: nothing pending.
	rv.machine_load(&machine, CLAIM_S, 4)
	rv.machine_load(&machine, rv.UART_BASE + 2, 1)
	rv.machine_store(&machine, CLAIM_S, 4, 10)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, 0)
}

@(test)
priority_and_threshold_decide :: proc(t: ^testing.T) {
	machine, plic, _ := machine_with_plic()
	defer rv.machine_destroy(&machine)
	set_up_like_xv6(&machine)
	uart_line_high(&machine)

	// Priority 0 means never.
	rv.machine_store(&machine, PRIORITY_UART, 4, 0)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, 0)
	// Priority must be above the threshold, not equal to it.
	rv.machine_store(&machine, PRIORITY_UART, 4, 3)
	rv.machine_store(&machine, THRESHOLD_S, 4, 3)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, 0)
	rv.machine_store(&machine, THRESHOLD_S, 4, 2)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, rv.MIP_SEIP)

	// Two sources: a made-up one at 5, always high. The higher priority
	// is claimed first; on a tie, the lower number.
	devices.plic_connect(plic, 5, nil, proc(_: rawptr) -> bool {return true})
	rv.machine_store(&machine, ENABLE_S, 4, 1 << 5 | 1 << 10)
	rv.machine_store(&machine, rv.PLIC_BASE + 4 * 5, 4, 7)
	first, _ := rv.machine_load(&machine, CLAIM_S, 4)
	testing.expect_value(t, first, 5) // priority 7 beats 3
	rv.machine_store(&machine, CLAIM_S, 4, 5)
	rv.machine_store(&machine, rv.PLIC_BASE + 4 * 5, 4, 3)
	first, _ = rv.machine_load(&machine, CLAIM_S, 4)
	testing.expect_value(t, first, 5) // both 3: the lower number
}

@(test)
complete_needs_the_source_enabled :: proc(t: ^testing.T) {
	machine, plic, _ := machine_with_plic()
	defer rv.machine_destroy(&machine)
	set_up_like_xv6(&machine)
	uart_line_high(&machine)
	rv.machine_load(&machine, CLAIM_S, 4) // 10 is in service
	// Completing through the machine context, where 10 isn't enabled:
	// ignored, as the spec says.
	rv.machine_store(&machine, rv.PLIC_BASE + 0x200004, 4, 10)
	testing.expect_value(t, plic.claimed, 1 << 10)
	rv.machine_store(&machine, CLAIM_S, 4, 10)
	testing.expect_value(t, plic.claimed, 0)
}

@(test)
undo_puts_a_claim_back :: proc(t: ^testing.T) {
	// lw t1, 4(s0), with s0 = the supervisor context's threshold: reads
	// claim. Stepping back un-claims the source, so SEIP is back.
	machine, plic, _ := machine_with_plic()
	defer rv.machine_destroy(&machine)
	LW_T1_4_S0 :: u32(0x0044_2303)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(LW_T1_4_S0))
	machine.cpu.pc = rv.RAM_BASE
	machine.cpu.regs[8] = THRESHOLD_S // s0
	set_up_like_xv6(&machine)
	uart_line_high(&machine)

	testing.expect(t, rv.machine_step(&machine) == nil) // the claim
	testing.expect_value(t, machine.cpu.regs[6], 10) // t1
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, 0)
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect_value(t, plic.claimed, 0)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, rv.MIP_SEIP)
}

@(test)
seip_is_the_written_bit_or_the_wire :: proc(t: ^testing.T) {
	// mip.SEIP reads as what software wrote OR the PLIC's supervisor
	// wire; neither can clear the other. csrw mip, t0 = 0x34429073.
	machine, _, _ := machine_with_plic()
	defer rv.machine_destroy(&machine)
	CSRW_MIP_T0 :: u32(0x3442_9073)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(CSRW_MIP_T0))
	rv.machine_store(&machine, rv.RAM_BASE + 4, 4, u64(CSRW_MIP_T0))
	machine.cpu.pc = rv.RAM_BASE
	set_up_like_xv6(&machine)
	uart_line_high(&machine) // the wire: SEIP = 1

	// Software writes 0: the wire still holds SEIP up.
	machine.cpu.regs[5] = 0 // t0
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, rv.MIP_SEIP)
	testing.expect(t, !machine.cpu.csr.seip_written)

	// Claim it: the wire drops, and so does SEIP (nothing written).
	rv.machine_load(&machine, CLAIM_S, 4)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, 0)

	// Software writes SEIP: it reads 1 though the wire is low.
	machine.cpu.regs[5] = rv.MIP_SEIP
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, rv.MIP_SEIP)
	// Undo puts back the bit software had written (0), not what mip read.
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect(t, !machine.cpu.csr.seip_written)
	testing.expect_value(t, machine.cpu.csr.mip & rv.MIP_SEIP, 0)
}

