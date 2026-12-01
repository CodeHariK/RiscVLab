package kernel

import "base:runtime"

// Virtual memory: xv6's kernel/vm.c. For now the kernel's own page table
// (kvmmake), which maps the devices and RAM at the addresses they have,
// and turning paging on (kvminithart). Processes' page tables (uvm...)
// come in O6, with the trampoline page and the kernel stacks.

kernel_pagetable: Pagetable

// The end of the kernel's code (kernel.ld's `etext`): code is mapped read
// and execute, everything after it read and write.
foreign {
	@(link_name = "etext")
	etext: [0]u8
}

// A page table that maps everything the kernel uses where it is.
kvmmake :: proc() -> Pagetable {
	kpgtbl := Pagetable(kalloc())
	runtime.memset(kpgtbl, 0, PGSIZE)

	kvmmap(kpgtbl, UART0, UART0, PGSIZE, PTE_R | PTE_W) // UART registers
	kvmmap(kpgtbl, VIRTIO0, VIRTIO0, PGSIZE, PTE_R | PTE_W) // the virtio disk
	kvmmap(kpgtbl, PLIC, PLIC, 0x400_0000, PTE_R | PTE_W) // the PLIC
	text_end := uintptr(&etext)
	// The kernel's code: executable, read-only.
	kvmmap(kpgtbl, KERNBASE, KERNBASE, text_end - KERNBASE, PTE_R | PTE_X)
	// Its data, and the rest of RAM.
	kvmmap(kpgtbl, text_end, text_end, PHYSTOP - text_end, PTE_R | PTE_W)
	// (O6b: the trampoline at the top.)
	// A kernel stack for each process.
	proc_mapstacks(kpgtbl)
	return kpgtbl
}

// Adds a mapping to the kernel's page table, at boot. Doesn't flush the
// TLB or turn paging on.
kvmmap :: proc(kpgtbl: Pagetable, va: uintptr, pa: uintptr, size: uintptr, perm: u64) {
	if mappages(kpgtbl, va, size, pa, perm) != 0 {
		panic("kvmmap")
	}
}

// The kernel's page table, which every hart shares.
kvminit :: proc() {
	kernel_pagetable = kvmmake()
}

// This hart uses the kernel's page table: paging on.
kvminithart :: proc "contextless" () {
	sfence_vma() // the page table's stores are done before it is used
	w_satp(make_satp(kernel_pagetable))
	sfence_vma() // forget any translations from before
}

// The entry in `pagetable` for virtual address `va`, going down the three
// levels of Sv39 (docs: sv39); with `alloc`, makes the page-table pages
// that are missing. nil if one is missing and `alloc` is false, or no page
// is left.
//
//   bits 63..39  zero (va < MAXVA)
//        38..30  the level-2 index
//        29..21  the level-1 index
//        20..12  the level-0 index
//        11..0   the offset in the page
walk :: proc(pagetable: Pagetable, va: uintptr, alloc: bool) -> ^Pte {
	if va >= MAXVA {
		panic("walk")
	}
	table := pagetable
	for level: uint = 2; level > 0; level -= 1 {
		pte := &table[px(level, va)]
		if pte^ & PTE_V != 0 {
			table = Pagetable(pte2pa(pte^))
		} else {
			if !alloc {
				return nil
			}
			table = Pagetable(kalloc())
			if table == nil {
				return nil
			}
			runtime.memset(table, 0, PGSIZE)
			pte^ = pa2pte(uintptr(table)) | PTE_V
		}
	}
	return &table[px(0, va)]
}

// The physical address a user virtual address maps to, or 0 if it isn't
// mapped (or isn't a user page).
walkaddr :: proc(pagetable: Pagetable, va: uintptr) -> uintptr {
	if va >= MAXVA {
		return 0
	}
	pte := walk(pagetable, va, false)
	if pte == nil || pte^ & PTE_V == 0 || pte^ & PTE_U == 0 {
		return 0
	}
	return pte2pa(pte^)
}

// Maps [va, va + size) to physical [pa, ...), with `perm`. va and size
// must be page-aligned. 0, or -1 if a page-table page couldn't be had.
mappages :: proc(pagetable: Pagetable, va: uintptr, size: uintptr, pa: uintptr, perm: u64) -> int {
	if va % PGSIZE != 0 {
		panic("mappages: va not aligned")
	}
	if size % PGSIZE != 0 {
		panic("mappages: size not aligned")
	}
	if size == 0 {
		panic("mappages: size")
	}
	a := va
	physical := pa
	last := va + size - PGSIZE
	for {
		pte := walk(pagetable, a, true)
		if pte == nil {
			return -1
		}
		if pte^ & PTE_V != 0 {
			panic("mappages: remap")
		}
		pte^ = pa2pte(physical) | perm | PTE_V
		if a == last {
			break
		}
		a += PGSIZE
		physical += PGSIZE
	}
	return 0
}
