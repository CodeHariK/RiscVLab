package kernel

// The process system calls: xv6's kernel/sysproc.c. Each returns what
// goes back to the user in a0; -1 is an error.

SBRK_EAGER :: 1 // sbrk's second argument: allocate the memory now,
SBRK_LAZY :: 2 // or when it is first used (vmfault)

ERROR :: ~u64(0) // -1

// exit(status): doesn't return.
sys_exit :: proc() -> u64 {
	kexit(argint(0))
}

// fork(): the child's pid in the parent, 0 in the child.
sys_fork :: proc() -> u64 {
	return u64(kfork())
}

// wait(&status): a child's pid, its exit status at the address (unless
// it is 0).
sys_wait :: proc() -> u64 {
	return u64(kwait(argaddr(0)))
}

// kill(pid)
sys_kill :: proc() -> u64 {
	return u64(kkill(argint(0)))
}

sys_getpid :: proc() -> u64 {
	return u64(myproc().pid)
}

// sbrk(n, how): grows (or shrinks) the process's memory by n bytes and
// returns where the old end was.
sys_sbrk :: proc() -> u64 {
	n := argint(0)
	how := argint(1)
	p := myproc()
	addr := p.sz
	if how == SBRK_EAGER || n < 0 {
		if growproc(n) < 0 {
			return ERROR
		}
	} else {
		// Lazily: a bigger size but no pages; vmfault maps each when the
		// process first uses it.
		if addr + uintptr(n) < addr || addr + uintptr(n) > TRAPFRAME {
			return ERROR
		}
		p.sz += uintptr(n)
	}
	return u64(addr)
}

// pause(n): sleeps for n timer ticks.
sys_pause :: proc() -> u64 {
	n := u32(max(argint(0), 0))
	acquire(&tickslock)
	ticks0 := ticks
	for ticks - ticks0 < n {
		if killed(myproc()) {
			release(&tickslock)
			return ERROR
		}
		sleep_prepare(&ticks)
		release(&tickslock)
		sleep()
		acquire(&tickslock)
	}
	release(&tickslock)
	return 0
}

// uptime(): timer ticks since boot.
sys_uptime :: proc() -> u64 {
	acquire(&tickslock)
	xticks := ticks
	release(&tickslock)
	return u64(xticks)
}
