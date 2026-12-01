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
		kinit() // physical page allocator
		kvminit() // create the kernel page table
		kvminithart() // turn on paging
		// O4's check: the allocator's pages, and paging on. It goes once
		// there is more to say.
		printk("hart %d: %d free pages, paging on (satp %p)\n", cpuid(), count_free_pages(), r_satp())
	}
	for {
	}
}

// For O4's check: how many pages are on the free list.
count_free_pages :: proc() -> int {
	count := 0
	acquire(&kmem.lock)
	for r := kmem.freelist; r != nil; r = r.next {
		count += 1
	}
	release(&kmem.lock)
	return count
}
