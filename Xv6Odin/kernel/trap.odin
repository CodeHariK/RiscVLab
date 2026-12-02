package kernel

// Traps: xv6's kernel/trap.c. An interrupt or exception goes to stvec:
//   - in supervisor mode, kernelvec (kernelvec.S): it saves the
//     registers on the kernel stack in use and calls kerneltrap;
//   - in user mode, uservec (trampoline.S): it saves the user registers
//     in the process's trapframe, switches to the kernel's stack and page
//     table and calls usertrap. usertrap returns to userret (just after
//     it in trampoline.S), which goes back to user mode.

tickslock: Spinlock
ticks: u32 // timer interrupts since boot, on hart 0: a tenth of a second each

foreign {
	kernelvec :: proc "c" () --- // kernelvec.S
	// trampoline.S: where it goes in from user mode, and back out.
	@(link_name = "uservec")
	uservec: [0]u8
	@(link_name = "userret")
	userret: [0]u8
}

// Where trampoline.S's code at `label` is in the trampoline page at
// TRAMPOLINE, which every page table maps (the kernel's code address of
// `label` isn't mapped in a user page table).
trampoline_address :: proc "contextless" (label: ^[0]u8) -> uintptr {
	return TRAMPOLINE + (uintptr(label) - uintptr(&trampoline))
}

trapinit :: proc "contextless" () {
	initlock(&tickslock, "time")
}

// This hart takes its traps in the kernel at kernelvec.
trapinithart :: proc "contextless" () {
	w_stvec(u64(uintptr(rawptr(kernelvec))))
}

// An interrupt, exception or system call from user mode, from uservec,
// on the process's kernel stack. Returns the user page table's satp, which
// userret switches to. "c": called from assembly, with no Odin context.
@(export, link_name = "usertrap")
usertrap :: proc "c" () -> u64 {
	context = kernel_context()
	if r_sstatus() & SSTATUS_SPP != 0 {
		panic("usertrap: not from user mode")
	}
	// Traps from here on are in the kernel: kerneltrap's.
	w_stvec(u64(uintptr(rawptr(kernelvec))))

	p := myproc()
	p.trapframe.epc = r_sepc() // the user pc

	which_dev := 0
	scause := r_scause()
	if scause == 8 {
		// A system call (ecall from user mode).
		if killed(p) {
			kexit(-1)
		}
		// sepc is the ecall: go back to the instruction after it.
		p.trapframe.epc += 4
		// An interrupt changes sepc, scause and sstatus: on only now that
		// they have been read.
		intr_on()
		syscall()
	} else {
		which_dev = devintr()
		if which_dev == 0 {
			// A page fault (13 load, 15 store) on memory sbrk handed out
			// lazily gets its page; anything else kills the process.
			if !((scause == 13 || scause == 15) && vmfault(p.pagetable, p.sz, uintptr(r_stval()), scause == 13) != 0) {
				printk("usertrap(): unexpected scause 0x%lx pid=%d\n", scause, p.pid)
				printk("            sepc=0x%lx stval=0x%lx\n", r_sepc(), r_stval())
				setkilled(p)
			}
		}
	}
	if killed(p) {
		kexit(-1)
	}
	// A timer interrupt: give up the hart.
	if which_dev == 2 {
		yield()
	}
	prepare_return()
	return make_satp(p.pagetable)
}

// Sets up the trapframe and the CSRs for going back to user mode.
prepare_return :: proc() {
	p := myproc()

	// stvec is about to point to uservec: a trap in the kernel would go
	// there, a disaster. Interrupts off until the sret.
	intr_off()
	w_stvec(u64(trampoline_address(&uservec)))

	// What uservec needs at the next trap from user mode.
	p.trapframe.kernel_satp = r_satp() // the kernel's page table
	p.trapframe.kernel_sp = u64(p.kstack + PGSIZE) // the process's kernel stack
	p.trapframe.kernel_trap = u64(uintptr(rawptr(usertrap)))
	p.trapframe.kernel_hartid = r_tp() // for cpuid()

	// What sret needs: the previous mode user (SPP 0), interrupts on in
	// user mode (SPIE), and the user pc.
	x := r_sstatus()
	x &= ~SSTATUS_SPP
	x |= SSTATUS_SPIE
	w_sstatus(x)
	w_sepc(p.trapframe.epc)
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
		case VIRTIO0_IRQ:
			virtio_disk_intr()
		case:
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
