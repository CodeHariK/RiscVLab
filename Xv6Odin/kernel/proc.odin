package kernel

import "base:intrinsics"
import "base:runtime"

// Processes: xv6's kernel/proc.h and proc.c. The process table, the
// per-CPU state, the scheduler, sleeping and waking up, and a process's
// user memory (its page table and trapframe), and a process's life: fork,
// exit, wait, kill.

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

// Where trampoline.S saves a process's user registers when it traps
// into the kernel, and what it needs to get there: a page per process,
// mapped at TRAPFRAME in its user page table (just below the trampoline).
// The offsets are trampoline.S's.
Trapframe :: struct {
	kernel_satp:   u64, //   0 the kernel's page table
	kernel_sp:     u64, //   8 the top of the process's kernel stack
	kernel_trap:   u64, //  16 usertrap
	epc:           u64, //  24 the user pc
	kernel_hartid: u64, //  32 the kernel's tp
	ra:            u64, //  40
	sp:            u64, //  48
	gp:            u64, //  56
	tp:            u64, //  64
	t0:            u64, //  72
	t1:            u64, //  80
	t2:            u64, //  88
	s0:            u64, //  96
	s1:            u64, // 104
	a0:            u64, // 112
	a1:            u64, // 120
	a2:            u64, // 128
	a3:            u64, // 136
	a4:            u64, // 144
	a5:            u64, // 152
	a6:            u64, // 160
	a7:            u64, // 168
	s2:            u64, // 176
	s3:            u64, // 184
	s4:            u64, // 192
	s5:            u64, // 200
	s6:            u64, // 208
	s7:            u64, // 216
	s8:            u64, // 224
	s9:            u64, // 232
	s10:           u64, // 240
	s11:           u64, // 248
	t3:            u64, // 256
	t4:            u64, // 264
	t5:            u64, // 272
	t6:            u64, // 280
}
#assert(offset_of(Trapframe, a0) == 112)
#assert(size_of(Trapframe) == 288)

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
	pagetable: Pagetable, // its user page table
	trapframe: ^Trapframe, // the page trampoline.S saves user registers in
	ctx:       Context, // swtch here to run the process
	ofile:     [NOFILE]^File, // open files, by file descriptor
	cwd:       ^Inode, // the current directory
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

	// A trapframe page.
	p.trapframe = (^Trapframe)(kalloc())
	if p.trapframe == nil {
		freeproc(p)
		release(&p.lock)
		return nil
	}
	// An empty user page table: just the trampoline and the trapframe.
	p.pagetable = proc_pagetable(p)
	if p.pagetable == nil {
		freeproc(p)
		release(&p.lock)
		return nil
	}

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
	if p.pagetable != nil {
		proc_freepagetable(p.pagetable, p.sz)
	}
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

// A user page table for `p`: no user memory yet, but the trampoline
// (only the kernel uses it, on the way in and out: no PTE_U) and p's
// trapframe just below it. nil if memory ran out.
proc_pagetable :: proc(p: ^Proc) -> Pagetable {
	pagetable := uvmcreate()
	if pagetable == nil {
		return nil
	}
	if mappages(pagetable, TRAMPOLINE, PGSIZE, uintptr(&trampoline), PTE_R | PTE_X) < 0 {
		uvmfree(pagetable, 0)
		return nil
	}
	if mappages(pagetable, TRAPFRAME, PGSIZE, uintptr(p.trapframe), PTE_R | PTE_W) < 0 {
		uvmunmap(pagetable, TRAMPOLINE, 1, false)
		uvmfree(pagetable, 0)
		return nil
	}
	return pagetable
}

// Frees a process's page table and its `sz` bytes of memory (not the
// trampoline, which is the kernel's, or the trapframe, freed by freeproc).
proc_freepagetable :: proc(pagetable: Pagetable, sz: uintptr) {
	uvmunmap(pagetable, TRAMPOLINE, 1, false)
	uvmunmap(pagetable, TRAPFRAME, 1, false)
	uvmfree(pagetable, sz)
}

// The first user program (initcode.S), assembled into the kernel.
foreign {
	@(link_name = "initcode")
	initcode: [0]u8
	@(link_name = "initcode_end")
	initcode_end: [0]u8
}

// The first process: initcode in page 0, run from address 0 with its
// stack at the top of the page. (O7: kexec("/init") instead.)
userinit :: proc() {
	p := allocproc()
	initproc = p
	code := ([^]u8)(&initcode)[:uintptr(&initcode_end) - uintptr(&initcode)]
	uvmfirst(p.pagetable, code)
	p.sz = PGSIZE
	p.trapframe.epc = 0 // the user pc
	p.trapframe.sp = PGSIZE // the user stack pointer
	copy(p.name[:], "initcode")
	p.cwd = namei("/") // (no disk read: "/" is just iget)

	// The console as file descriptor 0, read and write (init's
	// open("console") once there is a file system, O7).
	f := filealloc()
	f.type = .DEVICE
	f.major = CONSOLE
	f.readable = true
	f.writable = true
	p.ofile[0] = f

	p.state = .RUNNABLE
	release(&p.lock)
}

// Grows (or, with a negative n, shrinks) the process's memory by n bytes.
// 0, or -1 if there isn't the room or the memory.
growproc :: proc(n: int) -> int {
	p := myproc()
	sz := p.sz
	if n > 0 {
		if sz + uintptr(n) > TRAPFRAME {
			return -1
		}
		sz = uvmalloc(p.pagetable, sz, sz + uintptr(n), PTE_W)
		if sz == 0 {
			return -1
		}
	} else if n < 0 {
		sz = uvmdealloc(p.pagetable, sz, sz - uintptr(-n))
	}
	p.sz = sz
	return 0
}

// Marks a process to be killed: it exits at its next trap.
setkilled :: proc(p: ^Proc) {
	acquire(&p.lock)
	p.killed = true
	release(&p.lock)
}

killed :: proc(p: ^Proc) -> bool {
	acquire(&p.lock)
	k := p.killed
	release(&p.lock)
	return k
}

// A new process, a copy of this one: its memory, its registers, its
// name. It returns from the fork system call too, with 0. The child's
// pid, or -1.
kfork :: proc() -> int {
	p := myproc()
	np := allocproc()
	if np == nil {
		return -1
	}
	// Copy the user memory.
	if uvmcopy(p.pagetable, np.pagetable, p.sz) < 0 {
		freeproc(np)
		release(&np.lock)
		return -1
	}
	np.sz = p.sz

	// The same user registers, but fork returns 0 in the child.
	np.trapframe^ = p.trapframe^
	np.trapframe.a0 = 0
	// The same open files and current directory.
	for f, fd in p.ofile {
		if f != nil {
			np.ofile[fd] = filedup(f)
		}
	}
	np.cwd = idup(p.cwd)
	np.name = p.name
	pid := np.pid
	release(&np.lock)

	acquire(&wait_lock)
	np.parent = p
	release(&wait_lock)

	acquire(&np.lock)
	np.state = .RUNNABLE
	release(&np.lock)
	return pid
}

// Gives p's children to init, which waits for them. wait_lock must be
// held.
reparent :: proc(p: ^Proc) {
	for &pp in procs {
		if pp.parent == p {
			pp.parent = initproc
			wakeup(initproc)
		}
	}
}

// Exits the current process; doesn't return. It stays a ZOMBIE until its
// parent's wait frees it.
kexit :: proc(status: int) -> ! {
	p := myproc()
	if p == initproc {
		panic("init exiting")
	}
	when TRACE {
		printk("pid %d %s: exit(%d)\n", p.pid, proc_name(p), status)
	}
	// Close the open files, let go of the current directory.
	for &f in p.ofile {
		if f != nil {
			fileclose(f)
			f = nil
		}
	}
	begin_op()
	iput(p.cwd)
	end_op()
	p.cwd = nil

	acquire(&wait_lock)
	reparent(p)
	// The parent may be sleeping in wait.
	wakeup(p.parent)

	acquire(&p.lock)
	p.xstate = status
	p.state = .ZOMBIE
	release(&wait_lock)

	// Into the scheduler, never to come back.
	sched()
	panic("zombie exit")
}

// Waits for a child to exit, frees it, and returns its pid; puts its exit
// status (a 32-bit int) at user address `addr`, unless that is 0. -1 if
// there are no children, the process is killed, or `addr` is bad.
kwait :: proc(addr: uintptr) -> int {
	p := myproc()
	acquire(&wait_lock)
	for {
		// Look for a child that has exited.
		havekids := false
		for &pp in procs {
			if pp.parent != p {
				continue
			}
			// Make sure the child isn't still in kexit or swtch.
			acquire(&pp.lock)
			havekids = true
			if pp.state == .ZOMBIE {
				pid := pp.pid
				xstate := i32(pp.xstate)
				if addr != 0 && copyout(p.pagetable, p.sz, addr, &xstate, size_of(xstate)) < 0 {
					release(&pp.lock)
					release(&wait_lock)
					return -1
				}
				pp.parent = nil
				freeproc(&pp)
				release(&pp.lock)
				release(&wait_lock)
				return pid
			}
			release(&pp.lock)
		}
		if !havekids || killed(p) {
			release(&wait_lock)
			return -1
		}
		// Sleep until a child exits (kexit's wakeup(p.parent)).
		sleep_prepare(p)
		release(&wait_lock)
		sleep()
		acquire(&wait_lock)
	}
}

// Kills the process `pid`: it exits when it next goes back to user mode
// (usertrap); if it is sleeping, it wakes up to do so. 0, or -1 if there
// is no such process.
kkill :: proc(pid: int) -> int {
	if pid == 0 {
		return -1
	}
	for &p in procs {
		acquire(&p.lock)
		if p.pid == pid {
			p.killed = true
			if p.state == .SLEEPING {
				p.state = .RUNNABLE
			}
			release(&p.lock)
			return 0
		}
		release(&p.lock)
	}
	return -1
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

	if forkret_first {
		forkret_first = false
		// The file system: its setup reads the disk, which sleeps, so it
		// runs in a process. (O7d: then kexec("/init").)
		fsinit(ROOTDEV)
		when TRACE {
			// O7b's check, until exec loads /init (O7d): two files on
			// the disk, by path.
			for path in ([]string{"/init", "/README", "/console"}) {
				begin_op()
				ip := namei(path)
				if ip == nil {
					printk("namei %s: not found\n", path)
				} else {
					ilock(ip)
					printk("namei %s: inode %d, type %d, %d bytes, %d links\n", path, ip.inum, ip.type, ip.size, ip.nlink)
					iunlockput(ip)
				}
				end_op()
			}
		}
	}
	// Into user mode: prepare_return sets the CSRs, and userret (in the
	// trampoline page) switches to the user page table and srets.
	prepare_return()
	satp := make_satp(p.pagetable)
	to_user := transmute(proc "c" (satp: u64))trampoline_address(&userret)
	to_user(satp)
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

// Copies `length` bytes to `dst`: a user address of this process if
// `user`, else a kernel address. 0, or -1.
either_copyout :: proc(user: bool, dst: uintptr, src: rawptr, length: uintptr) -> int {
	if user {
		p := myproc()
		return copyout(p.pagetable, p.sz, dst, src, length)
	}
	runtime.mem_copy(rawptr(dst), src, int(length))
	return 0
}

// Copies `length` bytes from `src`: a user address of this process if
// `user`, else a kernel address. 0, or -1.
either_copyin :: proc(dst: rawptr, user: bool, src: uintptr, length: uintptr) -> int {
	if user {
		p := myproc()
		return copyin(p.pagetable, p.sz, dst, src, length)
	}
	runtime.mem_copy(dst, rawptr(src), int(length))
	return 0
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
