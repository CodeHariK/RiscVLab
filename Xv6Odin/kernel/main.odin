package kernel

import "base:runtime"

// start (start.odin) jumps here in supervisor mode, on every hart:
// xv6's kernel/main.c. Hart 0 sets the kernel up; the others wait for it
// (later). The setup grows piece by piece.
//
// "c": reached by mret, not called from Odin, so there is no Odin
// context yet: it is made here (the runtime's defaults, a nil
// allocator), with panics going to kernel_panic (printk.odin), for the
// Odin code the kernel runs.
main :: proc "c" () {
	context = runtime.default_context()
	context.assertion_failure_proc = kernel_panic
	if cpuid() == 0 {
		consoleinit()
		printkinit()
		printk("\n")
		printk("xv6odin kernel is booting\n")
		printk("\n")
		// O3's check that printk works; it goes once there is more to say.
		printk("hart %d: printk %d %u %x %p %s %c %%\n", cpuid(), -42, u32(42), 0xbeef, uintptr(0x80000000), "ok", 'x')
	}
	for {
	}
}
