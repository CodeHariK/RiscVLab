package kernel

// exec: xv6's kernel/exec.c. Replaces the process's memory with a program
// from the disk: its ELF segments, then a stack page (with a guard page
// below it) holding the argument strings and argv. The old memory is
// freed only once the new is all there, so a failed exec returns -1 to
// the program as it was.
//
// The new user memory, from 0:
//   [ text, data, bss (the segments) | guard page | stack page ]
//                                                  ^ sp: argv[], strings

USERSTACK :: 1 // user stack pages

// An ELF segment's flags as PTE permissions (PTE_R and PTE_U come from
// uvmalloc).
flags2perm :: proc(flags: u32) -> u64 {
	perm: u64 = 0
	if flags & ELF_PROG_FLAG_EXEC != 0 {
		perm = PTE_X
	}
	if flags & ELF_PROG_FLAG_WRITE != 0 {
		perm |= PTE_W
	}
	return perm
}

// Runs the program at `path` with arguments `argv`. Returns argc (which
// the system call puts in a0, main's first argument), or -1.
kexec :: proc(path: string, argv: []string) -> int {
	p := myproc()
	pagetable: Pagetable
	sz: uintptr = 0

	begin_op()
	ip := namei(path)
	if ip == nil {
		end_op()
		return -1
	}
	ilock(ip)

	// Fails: frees what was made so far.
	bad :: proc(pagetable: Pagetable, sz: uintptr, ip: ^Inode) -> int {
		if pagetable != nil {
			proc_freepagetable(pagetable, sz)
		}
		if ip != nil {
			iunlockput(ip)
			end_op()
		}
		return -1
	}

	// The ELF header.
	elf: Elfhdr
	if readi(ip, false, uintptr(&elf), 0, size_of(elf)) != size_of(elf) || elf.magic != ELF_MAGIC {
		return bad(pagetable, sz, ip)
	}
	pagetable = proc_pagetable(p)
	if pagetable == nil {
		return bad(pagetable, sz, ip)
	}

	// Each loadable segment into memory.
	ph: Proghdr
	off := u32(elf.phoff)
	for _ in 0 ..< elf.phnum {
		if readi(ip, false, uintptr(&ph), off, size_of(ph)) != size_of(ph) {
			return bad(pagetable, sz, ip)
		}
		off += size_of(ph)
		if ph.type != ELF_PROG_LOAD {
			continue
		}
		if ph.memsz < ph.filesz || ph.vaddr + ph.memsz < ph.vaddr || ph.vaddr % PGSIZE != 0 {
			return bad(pagetable, sz, ip)
		}
		sz1 := uvmalloc(pagetable, sz, uintptr(ph.vaddr + ph.memsz), flags2perm(ph.flags))
		if sz1 == 0 {
			return bad(pagetable, sz, ip)
		}
		sz = sz1
		if loadseg(pagetable, uintptr(ph.vaddr), ip, u32(ph.off), u32(ph.filesz)) < 0 {
			return bad(pagetable, sz, ip)
		}
	}
	iunlockput(ip)
	end_op()

	oldsz := p.sz

	// The stack: at the next page boundary, a guard page (no PTE_U: a
	// stack overflow faults) and USERSTACK pages.
	sz = pgroundup(sz)
	sz1 := uvmalloc(pagetable, sz, sz + (USERSTACK + 1) * PGSIZE, PTE_W)
	if sz1 == 0 {
		return bad(pagetable, sz, nil)
	}
	sz = sz1
	uvmclear(pagetable, sz - (USERSTACK + 1) * PGSIZE)
	sp := sz
	stackbase := sp - USERSTACK * PGSIZE

	// The argument strings onto the stack (each with its 0), noting where
	// each went in ustack.
	ustack: [MAXARG + 1]u64
	if len(argv) > MAXARG {
		return bad(pagetable, sz, nil)
	}
	zero: u8 = 0
	for arg, argc in argv {
		sp -= uintptr(len(arg) + 1)
		sp -= sp % 16 // RISC-V's sp is 16-byte aligned
		if sp < stackbase {
			return bad(pagetable, sz, nil)
		}
		if copyout(pagetable, sz, sp, raw_data(arg), uintptr(len(arg))) < 0 ||
		   copyout(pagetable, sz, sp + uintptr(len(arg)), &zero, 1) < 0 {
			return bad(pagetable, sz, nil)
		}
		ustack[argc] = u64(sp)
	}
	argc := len(argv)
	ustack[argc] = 0

	// Then argv itself: the pointers, and a 0 after them.
	sp -= uintptr(argc + 1) * size_of(u64)
	sp -= sp % 16
	if sp < stackbase {
		return bad(pagetable, sz, nil)
	}
	if copyout(pagetable, sz, sp, &ustack, uintptr(argc + 1) * size_of(u64)) < 0 {
		return bad(pagetable, sz, nil)
	}

	// main(argc, argv): argv in a1 (argc comes back as the system call's
	// result, in a0).
	p.trapframe.a1 = u64(sp)

	// The name: the path's last element.
	last := path
	for i := len(path) - 1; i >= 0; i -= 1 {
		if path[i] == '/' {
			last = path[i + 1:]
			break
		}
	}
	p.name = {}
	copy(p.name[:len(p.name) - 1], last)

	// Commit to the new memory; free the old.
	oldpagetable := p.pagetable
	p.pagetable = pagetable
	p.sz = sz
	p.trapframe.epc = elf.entry // the program's start (ulib.c's start)
	p.trapframe.sp = u64(sp)
	proc_freepagetable(oldpagetable, oldsz)
	return argc
}

// Reads `sz` bytes of `ip` from `offset` into the pages at `va` (mapped
// already, page-aligned). 0, or -1.
loadseg :: proc(pagetable: Pagetable, va: uintptr, ip: ^Inode, offset: u32, sz: u32) -> int {
	for i: u32 = 0; i < sz; i += PGSIZE {
		pa := walkaddr(pagetable, va + uintptr(i))
		if pa == 0 {
			panic("loadseg: address should exist")
		}
		n := min(sz - i, PGSIZE)
		if readi(ip, false, pa, offset + i, n) != int(n) {
			return -1
		}
	}
	return 0
}
