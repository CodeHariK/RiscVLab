package kernel

import "base:runtime"

// The physical page allocator: xv6's kernel/kalloc.c. It hands out whole
// 4096-byte pages, for page tables, user memory, kernel stacks and pipe
// buffers, from the RAM between the end of the kernel and PHYSTOP.
//
// The free pages are a linked list kept in the pages themselves: each
// free page starts with a pointer to the next. Taking one off the front
// (kalloc) or putting one back (kfree) is a few loads and stores.

// The first address after the kernel (kernel.ld's `end`).
foreign {
	@(link_name = "end")
	kernel_end: [0]u8
}

Run :: struct {
	next: ^Run,
}

kmem: struct {
	lock:     Spinlock,
	freelist: ^Run,
}

kinit :: proc() {
	initlock(&kmem.lock, "kmem")
	freerange(uintptr(&kernel_end), PHYSTOP)
}

// Puts every whole page in [start, end) on the free list.
freerange :: proc(start: uintptr, end: uintptr) {
	for p := pgroundup(start); p + PGSIZE <= end; p += PGSIZE {
		kfree(rawptr(p))
	}
}

// Frees the page at `pa`, which kalloc gave out (or kinit is handing over).
kfree :: proc(pa: rawptr) {
	address := uintptr(pa)
	if address % PGSIZE != 0 || address < uintptr(&kernel_end) || address >= PHYSTOP {
		panic("kfree")
	}
	// Junk, so code still using the page after freeing it goes wrong
	// quickly rather than quietly.
	runtime.memset(pa, 1, PGSIZE)

	r := (^Run)(pa)
	acquire(&kmem.lock)
	r.next = kmem.freelist
	kmem.freelist = r
	release(&kmem.lock)
}

// A page of physical memory, or nil if there are none left.
kalloc :: proc() -> rawptr {
	acquire(&kmem.lock)
	r := kmem.freelist
	if r != nil {
		kmem.freelist = r.next
	}
	release(&kmem.lock)
	if r != nil {
		runtime.memset(r, 5, PGSIZE) // junk: the caller must fill it in
	}
	return r
}
