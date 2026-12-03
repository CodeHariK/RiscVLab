package kernel

import "base:runtime"

// Virtual memory: xv6's kernel/vm.c. The kernel's own page table
// (kvmmake), which maps the devices and RAM at the addresses they have,
// and turning paging on (kvminithart); a process's page table (uvm...),
// and copying between it and the kernel (copyin, copyout, copyinstr).

kernel_pagetable: Pagetable

// The end of the kernel's code (kernel.ld's `etext`): code is mapped read
// and execute, everything after it read and write. `trampoline`
// (trampoline.S) is the page mapped at TRAMPOLINE.
foreign {
	@(link_name = "etext")
	etext: [0]u8
	@(link_name = "trampoline")
	trampoline: [0]u8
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
	// The trampoline, at the top of the kernel's address space too, so
	// its code keeps running when it switches page tables.
	kvmmap(kpgtbl, TRAMPOLINE, uintptr(&trampoline), PGSIZE, PTE_R | PTE_X)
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

// An empty user page table; nil if there is no page.
uvmcreate :: proc() -> Pagetable {
	pagetable := Pagetable(kalloc())
	if pagetable == nil {
		return nil
	}
	runtime.memset(pagetable, 0, PGSIZE)
	return pagetable
}

// Removes `npages` mappings from `va` (page-aligned); with `do_free`,
// frees their pages too. Pages that aren't mapped are skipped (sbrk's
// lazy pages may never have been used).
uvmunmap :: proc(pagetable: Pagetable, va: uintptr, npages: uintptr, do_free: bool) {
	if va % PGSIZE != 0 {
		panic("uvmunmap: not aligned")
	}
	for a := va; a < va + npages * PGSIZE; a += PGSIZE {
		pte := walk(pagetable, a, false)
		if pte == nil || pte^ & PTE_V == 0 {
			continue
		}
		if do_free {
			kfree(rawptr(pte2pa(pte^)))
		}
		pte^ = 0
	}
}

// Grows a process from `oldsz` to `newsz` bytes (neither need be
// page-aligned): zeroed pages, user-readable, plus `xperm`. The new size,
// or 0 if memory ran out (with what was added freed again).
uvmalloc :: proc(pagetable: Pagetable, oldsz: uintptr, newsz: uintptr, xperm: u64) -> uintptr {
	if newsz < oldsz {
		return oldsz
	}
	start := pgroundup(oldsz)
	for a := start; a < newsz; a += PGSIZE {
		mem := kalloc()
		if mem == nil {
			uvmdealloc(pagetable, a, start)
			return 0
		}
		runtime.memset(mem, 0, PGSIZE)
		if mappages(pagetable, a, PGSIZE, uintptr(mem), PTE_R | PTE_U | xperm) != 0 {
			kfree(mem)
			uvmdealloc(pagetable, a, start)
			return 0
		}
	}
	return newsz
}

// Shrinks a process from `oldsz` to `newsz` bytes, freeing the pages no
// longer used. Returns the new size.
uvmdealloc :: proc(pagetable: Pagetable, oldsz: uintptr, newsz: uintptr) -> uintptr {
	if newsz >= oldsz {
		return oldsz
	}
	if pgroundup(newsz) < pgroundup(oldsz) {
		npages := (pgroundup(oldsz) - pgroundup(newsz)) / PGSIZE
		uvmunmap(pagetable, pgroundup(newsz), npages, true)
	}
	return newsz
}

// Frees the page-table pages, from the top down. Every leaf mapping must
// already be gone.
freewalk :: proc(pagetable: Pagetable) {
	for i in 0 ..< 512 {
		pte := pagetable[i]
		if pte & PTE_V != 0 && pte & (PTE_R | PTE_W | PTE_X) == 0 {
			// Points to a lower-level page table.
			freewalk(Pagetable(pte2pa(pte)))
			pagetable[i] = 0
		} else if pte & PTE_V != 0 {
			panic("freewalk: leaf")
		}
	}
	kfree(rawptr(pagetable))
}

// Frees a process's memory (its `sz` bytes from 0), then its page table.
uvmfree :: proc(pagetable: Pagetable, sz: uintptr) {
	if sz > 0 {
		uvmunmap(pagetable, 0, pgroundup(sz) / PGSIZE, true)
	}
	freewalk(pagetable)
}

// Copies a parent's `sz` bytes of memory into a child's page table: new
// pages, same contents and permissions (pages sbrk handed out lazily and
// never used are skipped). 0, or -1 if memory ran out (with the copied
// pages freed).
uvmcopy :: proc(old: Pagetable, new: Pagetable, sz: uintptr) -> int {
	for i: uintptr = 0; i < sz; i += PGSIZE {
		pte := walk(old, i, false)
		if pte == nil || pte^ & PTE_V == 0 {
			continue
		}
		pa := pte2pa(pte^)
		flags := pte_flags(pte^)
		mem := kalloc()
		if mem == nil {
			uvmunmap(new, 0, i / PGSIZE, true)
			return -1
		}
		runtime.mem_copy(mem, rawptr(pa), PGSIZE)
		if mappages(new, i, PGSIZE, uintptr(mem), flags) != 0 {
			kfree(mem)
			uvmunmap(new, 0, i / PGSIZE, true)
			return -1
		}
	}
	return 0
}

// Loads the first user program into page 0 of `pagetable`, readable,
// writable and executable (until O7 loads /init from the file system).
uvmfirst :: proc(pagetable: Pagetable, code: []u8) {
	if len(code) >= PGSIZE {
		panic("uvmfirst: more than a page")
	}
	mem := kalloc()
	runtime.memset(mem, 0, PGSIZE)
	if mappages(pagetable, 0, PGSIZE, uintptr(mem), PTE_W | PTE_R | PTE_X | PTE_U) != 0 {
		panic("uvmfirst: mappages")
	}
	runtime.mem_copy(mem, raw_data(code), len(code))
}

// Copies `length` bytes from the kernel's `src` to user address `dstva`
// in `pagetable` (a process of `psz` bytes), a page at a time. 0, or -1 if
// an address isn't the process's or a page is read-only.
copyout :: proc(pagetable: Pagetable, psz: uintptr, dstva: uintptr, src: rawptr, length: uintptr) -> int {
	dst := dstva
	from := uintptr(src)
	left := length
	for left > 0 {
		va0 := pgrounddown(dst)
		if va0 >= MAXVA {
			return -1
		}
		pa0 := walkaddr(pagetable, va0)
		if pa0 == 0 {
			// Maybe a lazy sbrk page not used yet.
			pa0 = vmfault(pagetable, psz, va0, false)
			if pa0 == 0 {
				return -1
			}
		}
		// Not over the program's read-only code.
		if walk(pagetable, va0, false)^ & PTE_W == 0 {
			return -1
		}
		n := min(PGSIZE - (dst - va0), left)
		runtime.mem_copy(rawptr(pa0 + (dst - va0)), rawptr(from), int(n))
		left -= n
		from += n
		dst = va0 + PGSIZE
	}
	return 0
}

// Copies `length` bytes from user address `srcva` in `pagetable` (a
// process of `psz` bytes) to the kernel's `dst`. 0, or -1 if an address
// isn't the process's.
copyin :: proc(pagetable: Pagetable, psz: uintptr, dst: rawptr, srcva: uintptr, length: uintptr) -> int {
	to := uintptr(dst)
	src := srcva
	left := length
	for left > 0 {
		va0 := pgrounddown(src)
		pa0 := walkaddr(pagetable, va0)
		if pa0 == 0 {
			pa0 = vmfault(pagetable, psz, va0, true)
			if pa0 == 0 {
				return -1
			}
		}
		n := min(PGSIZE - (src - va0), left)
		runtime.mem_copy(rawptr(to), rawptr(pa0 + (src - va0)), int(n))
		left -= n
		to += n
		src = va0 + PGSIZE
	}
	return 0
}

// Copies a 0-terminated string from user address `srcva` into `dst`,
// stopping after the 0 or at the end of dst. The string (without the 0),
// or ok false if an address isn't the process's or there is no 0 in
// len(dst) bytes.
copyinstr :: proc(pagetable: Pagetable, psz: uintptr, dst: []u8, srcva: uintptr) -> (s: string, ok: bool) {
	src := srcva
	n := 0
	for n < len(dst) {
		va0 := pgrounddown(src)
		pa0 := walkaddr(pagetable, va0)
		if pa0 == 0 {
			pa0 = vmfault(pagetable, psz, va0, true)
			if pa0 == 0 {
				return "", false
			}
		}
		// The rest of this page, a byte at a time.
		page := ([^]u8)(rawptr(pa0))
		for i := src - va0; i < PGSIZE && n < len(dst); i += 1 {
			if page[i] == 0 {
				return string(dst[:n]), true
			}
			dst[n] = page[i]
			n += 1
		}
		src = va0 + PGSIZE
	}
	return "", false
}

// A process used an address below its size that has no page: memory sbrk
// handed out lazily. Maps a zeroed page there and returns its physical
// address; 0 if `va` is beyond the process, already mapped (a real
// fault), or memory ran out. (`read` is xv6's, unused.)
vmfault :: proc(pagetable: Pagetable, psz: uintptr, va: uintptr, read: bool) -> uintptr {
	if va >= psz {
		return 0
	}
	page := pgrounddown(va)
	if ismapped(pagetable, page) {
		return 0
	}
	mem := kalloc()
	if mem == nil {
		return 0
	}
	runtime.memset(mem, 0, PGSIZE)
	if mappages(pagetable, page, PGSIZE, uintptr(mem), PTE_W | PTE_U | PTE_R) != 0 {
		kfree(mem)
		return 0
	}
	return uintptr(mem)
}

// Is `va` mapped in `pagetable`?
ismapped :: proc(pagetable: Pagetable, va: uintptr) -> bool {
	pte := walk(pagetable, va, false)
	return pte != nil && pte^ & PTE_V != 0
}
