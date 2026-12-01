package kernel

import "base:intrinsics"

// Processes: xv6's kernel/proc.h and proc.c. The process table, the
// per-CPU state, the scheduler, and sleeping and waking up. Running user
// programs (the trapframe, the user page table) comes in O6b; fork, exit
// and wait in O6c.

// The registers swtch saves and restores (swtch.S): ra (where to go on),
// sp, and the callee-saved s0..s11. The caller-saved ones are saved by
// the code calling swtch, as for any call.
Context :: struct {
	ra:  u64,
	sp:  u64,
	s0:  u64,
	s1:  u64,
	s2:  u64,
	s3:  u64,
	s4:  u64,
	s5:  u64,
	s6:  u64,
	s7:  u64,
	s8:  u64,
	s9:  u64,
	s10: u64,
	s11: u64,
}

foreign {
	// Saves the registers in `old`, loads them from `new`: from then on
	// this hart runs whatever `new` was running (swtch.S).
	swtch :: proc "c" (old: ^Context, new: ^Context) ---
}

// Per-CPU state.
Cpu :: struct {
	process: ^Proc, // the process running on this hart, or nil
	ctx:     Context, // swtch here to enter scheduler()
	noff:    int, // depth of push_off() nesting
	intena:  bool, // were interrupts on before push_off()?
}

cpus: [NCPU]Cpu

Procstate :: enum {
	UNUSED,
	USED,
	SLEEPING,
	RUNNABLE,
	RUNNING,
	ZOMBIE,
}

// A process.
Proc :: struct {
	lock:      Spinlock,

	// p.lock must be held when using these:
	state:     Procstate,
	chan:      rawptr, // if not nil, sleeping on chan
	killed:    bool,
	xstate:    int, // exit status for the parent's wait
	pid:       int,

	// wait_lock must be held when using this:
	parent:    ^Proc,

	// Private to the process, so p.lock needn't be held:
	kstack:    uintptr, // virtual address of its kernel stack
	sz:        uintptr, // size of its memory (bytes)
	pagetable: Pagetable, // its user page table (O6b)
	trapframe: rawptr, // the page trampoline.S saves user registers in (O6b)
	ctx:       Context, // swtch here to run the process
	name:      [16]u8, // for debugging
}

procs: [NPROC]Proc
initproc: ^Proc

nextpid := 1
pid_lock: Spinlock

// Keeps a parent's wait from missing its child's exit; taken before any
// p.lock.
wait_lock: Spinlock

// A page for each process's kernel stack, high in the kernel's address
// space, each with an unmapped guard page below it (kstack, memlayout.odin).
proc_mapstacks :: proc(kpgtbl: Pagetable) {
	for i in 0 ..< NPROC {
		pa := kalloc()
		if pa == nil {
			panic("kalloc")
		}
		kvmmap(kpgtbl, kstack(i), uintptr(pa), PGSIZE, PTE_R | PTE_W)
	}
}

procinit :: proc() {
	initlock(&pid_lock, "nextpid")
	initlock(&wait_lock, "wait_lock")
	for &p, i in procs {
		initlock(&p.lock, "proc")
		p.state = .UNUSED
		p.kstack = kstack(i)
	}
}

// This hart's number: start put it in tp. Interrupts must be off, so the
// process can't move to another hart while using the answer.
cpuid :: proc "contextless" () -> int {
	return int(r_tp())
}

// This hart's Cpu. Interrupts must be off.
mycpu :: proc "contextless" () -> ^Cpu {
	return &cpus[cpuid()]
}

// The process running on this hart, or nil.
myproc :: proc() -> ^Proc {
	push_off()
	p := mycpu().process
	pop_off()
	return p
}

allocpid :: proc() -> int {
	acquire(&pid_lock)
	pid := nextpid
	nextpid += 1
	release(&pid_lock)
	return pid
}

// An UNUSED slot in the table, made ready to run in the kernel: it
// starts at forkret, on its kernel stack. Returned with p.lock held; nil
// if there is no free slot or no memory.
allocproc :: proc() -> ^Proc {
	p: ^Proc
	for &candidate in procs {
		acquire(&candidate.lock)
		if candidate.state == .UNUSED {
			p = &candidate
			break
		}
		release(&candidate.lock)
	}
	if p == nil {
		return nil
	}
	p.pid = allocpid()
	p.state = .USED

	// A trapframe page (O6b fills it in).
	p.trapframe = kalloc()
	if p.trapframe == nil {
		freeproc(p)
		release(&p.lock)
		return nil
	}
	// (O6b: an empty user page table.)

	// Its first scheduling swtches to forkret, on its kernel stack.
	p.ctx = {}
	p.ctx.ra = u64(uintptr(rawptr(forkret)))
	p.ctx.sp = u64(p.kstack + PGSIZE)
	return p
}

// Frees a process and what hangs off it. p.lock must be held.
freeproc :: proc(p: ^Proc) {
	if p.trapframe != nil {
		kfree(p.trapframe)
	}
	p.trapframe = nil
	// (O6b: the user page table and memory.)
	p.pagetable = nil
	p.sz = 0
	p.pid = 0
	p.parent = nil
	p.name = {}
	p.chan = nil
	p.killed = false
	p.xstate = 0
	p.state = .UNUSED
}

// The first process. (O6b: with a user program to run.)
userinit :: proc() {
	p := allocproc()
	initproc = p
	copy(p.name[:], "initcode")
	p.state = .RUNNABLE
	release(&p.lock)
}

// Each hart's scheduler, after main: picks a RUNNABLE process, swtches to
// it, and gets the hart back when the process gives it up (sched), for
// ever.
scheduler :: proc() {
	c := mycpu()
	c.process = nil
	for {
		// The last process may have left interrupts off: turn them on, so
		// a waiting device can be heard, then off again, so nothing comes
		// between the search and wfi.
		intr_on()
		intr_off()

		found := false
		for &p in procs {
			acquire(&p.lock)
			if p.state == .RUNNABLE {
				// Run it. It releases its lock, and takes it again before
				// swtching back here.
				p.state = .RUNNING
				c.process = &p
				swtch(&c.ctx, &p.ctx)

				// Back from the process (it changed its state first).
				mycpu().intena = false // don't turn interrupts on at the release
				c.process = nil
				found = true
			}
			release(&p.lock)
		}
		if !found {
			wfi() // nothing to run: wait for an interrupt
		}
	}
}

// Back to the scheduler. Must hold only p.lock, and have changed
// p.state. intena belongs to this kernel thread, not the hart, so it is
// kept across the switch.
sched :: proc() {
	p := myproc()
	if !holding(&p.lock) {
		panic("sched p->lock")
	}
	if mycpu().noff != 1 {
		panic("sched locks")
	}
	if p.state == .RUNNING {
		panic("sched RUNNING")
	}
	if intr_get() {
		panic("sched interruptible")
	}
	intena := mycpu().intena
	swtch(&p.ctx, &mycpu().ctx)
	mycpu().intena = intena
}

// Gives up the hart for one round.
yield :: proc() {
	p := myproc()
	acquire(&p.lock)
	p.state = .RUNNABLE
	sched()
	release(&p.lock)
}

forkret_first := true

// Where a new process starts: the scheduler's swtch "returns" here
// (allocproc set ctx.ra), on the process's kernel stack, holding p.lock.
// "c": entered by swtch's ret, with no Odin context.
@(export, link_name = "forkret")
forkret :: proc "c" () {
	context = kernel_context()
	p := myproc()
	release(&p.lock) // still held from the scheduler
	// The scheduler left interrupts off. (O6b: they come back on with the
	// return to user mode; a system call turns them on, in usertrap.)
	intr_on()

	if forkret_first {
		forkret_first = false
		// (O7: the file system, then kexec("/init").)
	}
	// O6a's check, until there is a user program to return to (O6b): the
	// process sleeps on ticks, as sys_pause does, and says when it wakes.
	for n in 1 ..= 3 {
		pause_ticks(1)
		printk("pid %d: woke up after tick %d\n", p.pid, n)
	}
	for {
		pause_ticks(10)
	}
}

// Sleeps for `n` timer ticks (sys_pause's loop, O6b's system call).
pause_ticks :: proc(n: u32) {
	acquire(&tickslock)
	ticks0 := ticks
	for ticks - ticks0 < n {
		sleep_prepare(&ticks)
		release(&tickslock)
		sleep()
		acquire(&tickslock)
	}
	release(&tickslock)
}

// Sleeping is in two steps, so no wakeup can be missed: sleep_prepare
// says which channel the process waits on, then (after releasing the
// lock that guards what it waits for) sleep sleeps, unless a wakeup on
// that channel came in between (it cleared p.chan).
sleep_prepare :: proc(chan: rawptr) {
	p := myproc()
	acquire(&p.lock)
	if chan == nil {
		panic("sleep_prepare: zero chan")
	}
	p.chan = chan
	release(&p.lock)
}

sleep :: proc() {
	p := myproc()
	acquire(&p.lock)
	if p.chan != nil {
		p.state = .SLEEPING
		sched()
	}
	release(&p.lock)
}

// Wakes every process waiting on `chan`.
wakeup :: proc(chan: rawptr) {
	for &p in procs {
		acquire(&p.lock)
		if p.chan == chan {
			p.chan = nil // the wakeup happened
			if p.state == .SLEEPING {
				p.state = .RUNNABLE
			}
		}
		release(&p.lock)
	}
}

// Ctrl-P: a line per process. No lock, so a stuck machine still answers.
procdump :: proc() {
	printk("\n")
	for &p in procs {
		if p.state == .UNUSED {
			continue
		}
		state: string
		switch p.state {
		case .UNUSED:
			state = "unused"
		case .USED:
			state = "used"
		case .SLEEPING:
			state = "sleep "
		case .RUNNABLE:
			state = "runble"
		case .RUNNING:
			state = "run   "
		case .ZOMBIE:
			state = "zombie"
		}
		printk("%d %s %s\n", p.pid, state, proc_name(&p))
	}
}

// A process's name, as a string (the bytes up to the first 0).
proc_name :: proc(p: ^Proc) -> string {
	length := 0
	for length < len(p.name) && p.name[length] != 0 {
		length += 1
	}
	return string(p.name[:length])
}

// Keeps the other harts in main until hart 0 has set the kernel up.
started: bool

started_get :: proc "contextless" () -> bool {
	return intrinsics.volatile_load(&started)
}
