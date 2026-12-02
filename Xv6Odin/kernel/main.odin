package kernel

import "base:intrinsics"
import "base:runtime"

// start (start.odin) jumps here in supervisor mode, on every hart:
// xv6's kernel/main.c. Hart 0 sets the kernel up; the others wait for
// it, set up their own part, and all of them run the scheduler.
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
		procinit() // process table
		trapinit() // trap vectors
		trapinithart() // install kernel trap vector
		plicinit() // set up interrupt controller
		plicinithart() // ask PLIC for device interrupts
		binit() // buffer cache
		iinit() // inode table
		fileinit() // file table
		virtio_disk_init() // emulated hard disk
		userinit() // first user process
		intrinsics.atomic_thread_fence(.Seq_Cst)
		intrinsics.volatile_store(&started, true)
	} else {
		for !started_get() {
		}
		intrinsics.atomic_thread_fence(.Seq_Cst)
		printk("hart %d starting\n", cpuid())
		kvminithart() // turn on paging
		trapinithart() // install kernel trap vector
		plicinithart() // ask PLIC for device interrupts
	}
	scheduler()
}

// The Odin context the kernel's code runs with: the runtime's defaults (a
// nil allocator), with panics going to kernel_panic (printk.odin). Made
// wherever the kernel is entered from assembly: main, kerneltrap, forkret.
kernel_context :: proc "contextless" () -> runtime.Context {
	c := runtime.default_context()
	c.assertion_failure_proc = kernel_panic
	return c
}
