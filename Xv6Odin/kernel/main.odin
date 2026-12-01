package kernel

import "base:runtime"

// start (start.odin) jumps here in supervisor mode, on every hart:
// xv6's kernel/main.c. Hart 0 sets the kernel up; the others wait for it
// (later). The setup grows piece by piece.
//
// "c": reached by mret, not called from Odin, so there is no Odin
// context yet: it is made here (kernel_context).
main :: proc "c" () {
	context = kernel_context()
	if cpuid() == 0 {
		consoleinit()
		printkinit()
		printk("\n")
		printk("xv6odin kernel is booting\n")
		printk("\n")
		kinit() // physical page allocator
		kvminit() // create the kernel page table
		kvminithart() // turn on paging
		trapinit() // trap vectors
		trapinithart() // install kernel trap vector
		plicinit() // set up interrupt controller
		plicinithart() // ask PLIC for device interrupts
	}
	// O5's check, until there is a scheduler: interrupts on, waiting for
	// them (wfi), until 5 timer ticks have come; typed keys are echoed by
	// consoleintr meanwhile.
	intr_on()
	said := false
	for {
		wfi()
		if cpuid() == 0 && !said && ticks >= 5 {
			printk("hart 0: 5 timer interrupts\n")
			said = true
		}
	}
}

// The Odin context the kernel's code runs with: the runtime's defaults (a
// nil allocator), with panics going to kernel_panic (printk.odin). Made
// wherever the kernel is entered from assembly: main, kerneltrap.
kernel_context :: proc "contextless" () -> runtime.Context {
	c := runtime.default_context()
	c.assertion_failure_proc = kernel_panic
	return c
}
