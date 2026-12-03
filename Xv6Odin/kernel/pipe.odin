package kernel

// Pipes: xv6's kernel/pipe.c. A pipe is a PIPESIZE-byte circular buffer
// with two Files: the read end and the write end. A reader sleeps while it
// is empty (and the write end is open: once it is closed, a read gets 0,
// the end); a writer sleeps while it is full.

PIPESIZE :: 512

Pipe :: struct {
	lock:      Spinlock,
	data:      [PIPESIZE]u8,
	nread:     u32, // bytes read so far
	nwrite:    u32, // bytes written so far
	readopen:  bool, // is the read end open?
	writeopen: bool, // is the write end open?
}
#assert(size_of(Pipe) <= PGSIZE)

// A pipe (a page of its own) and its two ends: ok false if there are no
// Files or no memory.
pipealloc :: proc() -> (rf: ^File, wf: ^File, ok: bool) {
	rf = filealloc()
	wf = filealloc() if rf != nil else nil
	pi := (^Pipe)(kalloc()) if wf != nil else nil
	if pi == nil {
		if rf != nil {
			fileclose(rf)
		}
		if wf != nil {
			fileclose(wf)
		}
		return nil, nil, false
	}
	pi.readopen = true
	pi.writeopen = true
	pi.nwrite = 0
	pi.nread = 0
	initlock(&pi.lock, "pipe")
	rf.type = .PIPE
	rf.readable = true
	rf.writable = false
	rf.pipe = pi
	wf.type = .PIPE
	wf.readable = false
	wf.writable = true
	wf.pipe = pi
	return rf, wf, true
}

// One end closes; when both have, the pipe is freed.
pipeclose :: proc(pi: ^Pipe, writable: bool) {
	acquire(&pi.lock)
	if writable {
		pi.writeopen = false
		wakeup(&pi.nread)
	} else {
		pi.readopen = false
		wakeup(&pi.nwrite)
	}
	if !pi.readopen && !pi.writeopen {
		release(&pi.lock)
		kfree(pi)
	} else {
		release(&pi.lock)
	}
}

// Writes n bytes from user address `addr`, sleeping while the pipe is
// full. The bytes written, or -1 if the read end is closed (or the
// process is killed).
pipewrite :: proc(pi: ^Pipe, addr: uintptr, n: int) -> int {
	pr := myproc()
	i := 0
	acquire(&pi.lock)
	for i < n {
		if !pi.readopen || killed(pr) {
			release(&pi.lock)
			return -1
		}
		if pi.nwrite == pi.nread + PIPESIZE {
			// Full: wake the reader, wait for room.
			wakeup(&pi.nread)
			sleep_prepare(&pi.nwrite)
			release(&pi.lock)
			sleep()
			acquire(&pi.lock)
		} else {
			ch: u8
			if copyin(pr.pagetable, pr.sz, &ch, addr + uintptr(i), 1) == -1 {
				if i == 0 {
					i = -1
				}
				break
			}
			pi.data[pi.nwrite % PIPESIZE] = ch
			pi.nwrite += 1
			i += 1
		}
	}
	wakeup(&pi.nread)
	release(&pi.lock)
	return i
}

// Reads up to n bytes to user address `addr`, sleeping while the pipe is
// empty and the write end open. The bytes read: 0 at the end.
piperead :: proc(pi: ^Pipe, addr: uintptr, n: int) -> int {
	pr := myproc()
	acquire(&pi.lock)
	for n > 0 && pi.nread == pi.nwrite && pi.writeopen {
		if killed(pr) {
			release(&pi.lock)
			return -1
		}
		sleep_prepare(&pi.nread)
		release(&pi.lock)
		sleep()
		acquire(&pi.lock)
	}
	i := 0
	for i < n && pi.nread != pi.nwrite {
		ch := pi.data[pi.nread % PIPESIZE]
		if copyout(pr.pagetable, pr.sz, addr + uintptr(i), &ch, 1) == -1 {
			if i == 0 {
				i = -1
			}
			break
		}
		pi.nread += 1
		i += 1
	}
	wakeup(&pi.nwrite) // room for the writer
	release(&pi.lock)
	return i
}
