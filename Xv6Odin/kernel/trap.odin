package kernel

// Traps: xv6's kernel/trap.c, the kernel's side for now. An interrupt or
// exception in supervisor mode goes to stvec, kernelvec (kernelvec.S),
// which saves the registers and calls kerneltrap. Traps from user mode
// (usertrap, through the trampoline) come with processes (O6).

tickslock: Spinlock
ticks: u32 // timer interrupts since boot, on hart 0: a tenth of a second each

foreign {
	kernelvec :: proc "c" () --- // kernelvec.S
}

trapinit :: proc "contextless" () {
	initlock(&tickslock, "time")
}

// This hart takes its traps in the kernel at kernelvec.
trapinithart :: proc "contextless" () {
	w_stvec(u64(uintptr(rawptr(kernelvec))))
}

// Interrupts and exceptions in supervisor mode, from kernelvec, on the
// stack that was in use. "c": called from assembly, with no Odin context.
@(export, link_name = "kerneltrap")
kerneltrap :: proc "c" () {
	context = kernel_context()
	sepc := r_sepc()
	sstatus := r_sstatus()
	scause := r_scause()

	if sstatus & SSTATUS_SPP == 0 {
		panic("kerneltrap: not from supervisor mode")
	}
	if intr_get() {
		panic("kerneltrap: interrupts enabled")
	}
	which_dev := devintr()
	if which_dev == 0 {
		// Not an interrupt we know: an exception in the kernel is a bug.
		printk("scause=0x%lx sepc=0x%lx stval=0x%lx\n", scause, r_sepc(), r_stval())
		panic("kerneltrap")
	}
	// A timer interrupt in a process: give up the hart, so others run.
	if which_dev == 2 && myproc() != nil {
		yield()
	}

	// What a handler did may have changed sepc and sstatus (another
	// trap): put them back for kernelvec's sret.
	w_sepc(sepc)
	w_sstatus(sstatus)
}

// A timer interrupt: a tick, and the next one asked for.
clockintr :: proc() {
	if cpuid() == 0 {
		acquire(&tickslock)
		ticks += 1
		wakeup(&ticks)
		release(&tickslock)
	}
	// The next interrupt in 1,000,000 ticks (0.1 s at 10 MHz). Moving
	// stimecmp past the time also lowers this one.
	w_stimecmp(r_time() + 1_000_000)
}

// An external (device) interrupt or a timer interrupt: handles it.
// 2: the timer; 1: a device; 0: neither (not an interrupt we know).
devintr :: proc() -> int {
	scause := r_scause()
	switch scause {
	case 0x8000_0000_0000_0009: // supervisor external interrupt, from the PLIC
		irq := plic_claim() // which device
		switch irq {
		case 0:
		case UART0_IRQ:
			uartintr()
		case:
			// (O7: the virtio disk.)
			printk("unexpected interrupt irq=%d\n", irq)
		}
		// Each device interrupts once at a time: let it again.
		if irq != 0 {
			plic_complete(irq)
		}
		return 1
	case 0x8000_0000_0000_0005: // supervisor timer interrupt
		clockintr()
		return 2
	}
	return 0
}
