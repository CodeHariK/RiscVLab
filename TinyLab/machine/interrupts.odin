package machine

// Interrupts and the timer (docs/machine.md: Traps, The timer). An
// interrupt is a trap a device asks for, not an instruction: the CPU
// takes it between two instructions.
//
// Two kinds, each a bit in sip (pending) and sie (enabled), RISC-V's:
//   STIP / STIE (bit 5): the timer, pending while time >= stimecmp
//   SEIP / SEIE (bit 9): a device, through the interrupt controller (T4c)
// In kernel mode one is taken only with sstatus.SIE on; in user mode
// always (a user program can't turn the kernel's interrupts off).

// sip: the interrupts pending now.
interrupts_pending :: proc() -> u32 {
	pending: u32 = 0
	if cpu.time >= csrs.stimecmp {
		pending |= INTERRUPT_TIMER
	}
	// (T4c: INTERRUPT_DEVICE, from the interrupt controller.)
	return pending
}

// The interrupt the CPU must take before the next instruction, if any:
// pending, enabled in sie, and (in kernel mode) SIE on. A device goes
// before the timer, in RISC-V's order.
interrupt_to_take :: proc() -> (cause: u32, ok: bool) {
	if cpu.mode == .Kernel && csrs.sstatus & SSTATUS_SIE == 0 {
		return 0, false
	}
	ready := interrupts_pending() & csrs.sie
	switch {
	case ready & INTERRUPT_DEVICE != 0:
		return CAUSE_DEVICE_INTERRUPT, true
	case ready & INTERRUPT_TIMER != 0:
		return CAUSE_TIMER_INTERRUPT, true
	}
	return 0, false
}
