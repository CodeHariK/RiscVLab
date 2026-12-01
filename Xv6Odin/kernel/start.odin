package kernel

// Where entry.S jumps, in machine mode, on the hart's own stack: xv6's
// kernel/start.c. Machine mode hands almost everything to the kernel,
// which runs in supervisor mode: it delegates traps, opens memory to it,
// turns the supervisor timer on, then "returns" (mret) into main in
// supervisor mode.
//
// "c": entry.S calls it as a plain function, with no Odin context.
@(export, link_name = "start")
start :: proc "c" () {
	// mret goes to the mode in mstatus.MPP: supervisor.
	x := r_mstatus()
	x &= ~MSTATUS_MPP_MASK
	x |= MSTATUS_MPP_S
	w_mstatus(x)

	// ...and to the address in mepc: main.
	w_mepc(u64(uintptr(rawptr(main))))

	// Paging off for now (main turns it on).
	w_satp(0)

	// Every exception and interrupt to supervisor mode: the kernel's trap
	// handler takes them, not machine mode.
	w_medeleg(0xffff)
	w_mideleg(0xffff)
	w_sie(r_sie() | SIE_SEIE | SIE_STIE)

	// Physical memory protection: let supervisor mode reach all of
	// physical memory (one region, top of range 0x3fffffffffffff, R W X).
	w_pmpaddr0(0x3f_ffff_ffff_ffff)
	w_pmpcfg0(0xf)

	// The hart sets page tables' A (accessed) and D (dirty) bits.
	w_menvcfg(r_menvcfg() | MENVCFG_ADUE)

	timerinit()

	// Each hart keeps its number in tp, for cpuid().
	w_tp(r_mhartid())

	mret() // into main, in supervisor mode
}

// Asks for timer interrupts, as supervisor mode's own (Sstc): no
// machine-mode timer handler needed.
timerinit :: proc "c" () {
	// stimecmp on.
	w_menvcfg(r_menvcfg() | MENVCFG_STCE)
	// Supervisor mode may read time and use stimecmp.
	w_mcounteren(r_mcounteren() | 2)
	// The first timer interrupt: 1,000,000 ticks from now (0.1 s at
	// QEMU's 10 MHz).
	w_stimecmp(r_time() + 1_000_000)
}
