package machine

// Interrupts and the timer (docs/machine.md: Traps, The timer). An
// interrupt is a trap a device asks for, not an instruction: the CPU
// takes it between two instructions.
//
// Two kinds, each a bit in sip (pending) and sie (enabled), RISC-V's:
//   STIP / STIE (bit 5): the timer, pending while time >= stimecmp
//   SEIP / SEIE (bit 9): a device, through the interrupt controller
//                        (interrupt_controller.odin)
// In kernel mode one is taken only with sstatus.SIE on; in user mode
// always (a user program can't turn the kernel's interrupts off).

WFI :: 0x10500073

// wfi: wait for an interrupt. Kernel mode only (in user mode: illegal).
// Nothing runs while waiting, so instead of stepping through empty time
// the clock jumps to the moment the timer will fire, or a disk command
// will finish (disk.odin), whichever is first; the next step then takes
// the interrupt (if SIE is on; with SIE off, wfi just ends and the
// kernel goes on). It waits for an interrupt that is enabled in sie,
// whatever SIE says, as RISC-V's wfi does. With nothing enabled that
// could ever come, it would wait for ever: the machine stops.
exec_wfi :: proc() -> Stop {
	path_push(.Exec_Wfi)
	if cpu.mode != .Kernel {
		return .Illegal
	}
	if interrupts_pending() & csrs.sie != 0 {
		return .None // one is waiting already
	}
	wake := max(u64) // the time the first interrupt that can come comes
	if csrs.sie & INTERRUPT_TIMER != 0 && csrs.stimecmp > cpu.time {
		wake = csrs.stimecmp
	}
	if csrs.sie & INTERRUPT_DEVICE != 0 && intc_enable & DEVICE_DISK != 0 && disk.status & DISK_BUSY != 0 {
		wake = min(wake, disk.done_at)
	}
	if wake != max(u64) {
		// The next step adds 1: it will see time == wake.
		effect.waited = wake - 1 - cpu.time
		cpu.time = wake - 1
		return .None
	}
	// No timer or disk to wait for, and no device interrupt pending. In
	// tinyemu typed input is all there from the start (--input), so
	// nothing else can come. (tinydbg lets the program go on if something is typed in
	// its Console: the wfi runs again, and the interrupt is taken.)
	return .Wait_Forever
}

// sip: the interrupts pending now.
interrupts_pending :: proc() -> u32 {
	pending: u32 = 0
	if cpu.time >= csrs.stimecmp {
		pending |= INTERRUPT_TIMER
	}
	if intc_pending() & intc_enable != 0 {
		pending |= INTERRUPT_DEVICE
	}
	return pending
}

// The interrupt the CPU must take before the next instruction, if any:
// pending, enabled in sie, and (in kernel mode) SIE on. A device goes
// before the timer, in RISC-V's order.
interrupt_to_take :: proc() -> (cause: u32, ok: bool) {
	path_push(.Interrupt_To_Take)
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
