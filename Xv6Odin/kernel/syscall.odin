package kernel

// System calls: xv6's kernel/syscall.c. A user program puts the call's
// number in a7 and its arguments in a0..a5, and runs ecall; usertrap
// calls syscall, which runs the call and puts its result in the saved
// a0, which userret restores.
//
// Built with TRACE (make TRACE=1), every call is printed:
//   pid 1 initcode: sbrk(4096, 2) -> 4096
//   pid 2 initcode: exit(7)

TRACE :: #config(TRACE, false)

// The numbers user programs use (xv6's syscall.h; the rest come with
// their calls).
SYS_fork :: 1
SYS_exit :: 2
SYS_wait :: 3
SYS_read :: 5
SYS_kill :: 6
SYS_getpid :: 11
SYS_sbrk :: 12
SYS_pause :: 13
SYS_dup :: 10
SYS_uptime :: 14
SYS_write :: 16
SYS_close :: 21

Syscall :: struct {
	name:  string,
	nargs: int, // for TRACE
	call:  proc() -> u64,
}

syscalls := [?]Syscall {
	SYS_fork   = {"fork", 0, sys_fork},
	SYS_exit   = {"exit", 1, sys_exit}, // doesn't return: kexit traces it
	SYS_wait   = {"wait", 1, sys_wait},
	SYS_read   = {"read", 3, sys_read},
	SYS_kill   = {"kill", 1, sys_kill},
	SYS_dup    = {"dup", 1, sys_dup},
	SYS_getpid = {"getpid", 0, sys_getpid},
	SYS_sbrk   = {"sbrk", 2, sys_sbrk},
	SYS_pause  = {"pause", 1, sys_pause},
	SYS_uptime = {"uptime", 0, sys_uptime},
	SYS_write  = {"write", 3, sys_write},
	SYS_close  = {"close", 1, sys_close},
}

syscall :: proc() {
	p := myproc()
	num := int(p.trapframe.a7)
	if num <= 0 || num >= len(syscalls) || syscalls[num].call == nil {
		printk("%d %s: unknown sys call %d\n", p.pid, proc_name(p), num)
		p.trapframe.a0 = ~u64(0) // -1
		return
	}
	call := syscalls[num]
	when TRACE {
		// The arguments before the call: it may change a0.
		args: [6]u64
		for i in 0 ..< call.nargs {
			args[i] = argraw(i)
		}
	}
	p.trapframe.a0 = call.call()
	when TRACE {
		printk("pid %d %s: %s(", p.pid, proc_name(p), call.name)
		for i in 0 ..< call.nargs {
			if i > 0 {
				printk(", ")
			}
			printk("%d", i64(args[i]))
		}
		printk(") -> %d\n", i64(p.trapframe.a0))
	}
}

// The nth argument register, as the process left it.
argraw :: proc(n: int) -> u64 {
	tf := myproc().trapframe
	switch n {
	case 0:
		return tf.a0
	case 1:
		return tf.a1
	case 2:
		return tf.a2
	case 3:
		return tf.a3
	case 4:
		return tf.a4
	case 5:
		return tf.a5
	}
	panic("argraw")
}

// The nth argument as a 32-bit int (C's int).
argint :: proc(n: int) -> int {
	return int(i32(argraw(n)))
}

// The nth argument as a user address: not checked here, copyin and
// copyout check it.
argaddr :: proc(n: int) -> uintptr {
	return uintptr(argraw(n))
}

// The u64 at user address `addr`. ok is false if it isn't the process's.
fetchaddr :: proc(addr: uintptr) -> (value: u64, ok: bool) {
	p := myproc()
	// Both tests: addr + 8 may wrap around.
	if addr >= p.sz || addr + size_of(u64) > p.sz {
		return 0, false
	}
	if copyin(p.pagetable, p.sz, &value, addr, size_of(value)) != 0 {
		return 0, false
	}
	return value, true
}
