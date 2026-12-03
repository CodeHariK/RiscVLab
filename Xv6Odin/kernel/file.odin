package kernel

// Open files: xv6's kernel/file.h and file.c. A file descriptor is an
// index into the process's ofile table; each entry points to a File in
// the system-wide table, which fork and dup share (ref counts them).
//
// A File is one of:
//   PIPE    an end of a pipe (pipe.odin)
//   INODE   a file on the disk, read and written at `off`
//   DEVICE  a device (the console) through devsw[major]

NOFILE :: 16 // open files per process
NFILE :: 100 // open files in the system
NDEV :: 10 // highest major device number

CONSOLE :: 1 // the console's major device number

Filetype :: enum {
	NONE,
	PIPE,
	INODE,
	DEVICE,
}

File :: struct {
	type:     Filetype,
	ref:      int, // how many ofile entries point to it
	readable: bool,
	writable: bool,
	pipe:     ^Pipe, // PIPE
	ip:       ^Inode, // INODE and DEVICE
	off:      u32, // INODE: where the next read or write goes
	major:    int, // DEVICE: which devsw entry
}

// A device's read and write: `user` says whether `addr` is a user
// address (copyout / copyin) or a kernel one. They return the bytes done,
// or -1.
Devsw :: struct {
	read:  proc(user: bool, addr: uintptr, n: int) -> int,
	write: proc(user: bool, addr: uintptr, n: int) -> int,
}

devsw: [NDEV]Devsw

ftable: struct {
	lock: Spinlock,
	file: [NFILE]File,
}

fileinit :: proc "contextless" () {
	initlock(&ftable.lock, "ftable")
}

// A free File, with ref 1; nil if all are in use.
filealloc :: proc() -> ^File {
	acquire(&ftable.lock)
	defer release(&ftable.lock)
	for &f in ftable.file {
		if f.ref == 0 {
			f.ref = 1
			return &f
		}
	}
	return nil
}

// One more reference to f (fork, dup).
filedup :: proc(f: ^File) -> ^File {
	acquire(&ftable.lock)
	if f.ref < 1 {
		panic("filedup")
	}
	f.ref += 1
	release(&ftable.lock)
	return f
}

// One reference fewer; at none, the File is free again, and its pipe end
// closes or its inode is let go of.
fileclose :: proc(f: ^File) {
	acquire(&ftable.lock)
	if f.ref < 1 {
		panic("fileclose")
	}
	f.ref -= 1
	if f.ref > 0 {
		release(&ftable.lock)
		return
	}
	ff := f^
	f.ref = 0
	f.type = .NONE
	release(&ftable.lock)

	#partial switch ff.type {
	case .PIPE:
		pipeclose(ff.pipe, ff.writable)
	case .INODE, .DEVICE:
		begin_op()
		iput(ff.ip)
		end_op()
	}
}

// f's Stat, to user address `addr`. 0, or -1.
filestat :: proc(f: ^File, addr: uintptr) -> int {
	p := myproc()
	if f.type == .INODE || f.type == .DEVICE {
		st: Stat
		ilock(f.ip)
		stati(f.ip, &st)
		iunlock(f.ip)
		if copyout(p.pagetable, p.sz, addr, &st, size_of(st)) < 0 {
			return -1
		}
		return 0
	}
	return -1
}

// Reads up to n bytes into user address `addr`. The bytes read, or -1.
fileread :: proc(f: ^File, addr: uintptr, n: int) -> int {
	if !f.readable || n < 0 {
		return -1
	}
	#partial switch f.type {
	case .PIPE:
		return piperead(f.pipe, addr, n)
	case .DEVICE:
		if f.major < 0 || f.major >= NDEV || devsw[f.major].read == nil {
			return -1
		}
		return devsw[f.major].read(true, addr, n)
	case .INODE:
		ilock(f.ip)
		r := readi(f.ip, true, addr, f.off, u32(n))
		if r > 0 {
			f.off += u32(r)
		}
		iunlock(f.ip)
		return r
	}
	panic("fileread")
}

// Writes n bytes from user address `addr`. The bytes written, or -1.
filewrite :: proc(f: ^File, addr: uintptr, n: int) -> int {
	if !f.writable || n < 0 {
		return -1
	}
	#partial switch f.type {
	case .PIPE:
		return pipewrite(f.pipe, addr, n)
	case .DEVICE:
		if f.major < 0 || f.major >= NDEV || devsw[f.major].write == nil {
			return -1
		}
		return devsw[f.major].write(true, addr, n)
	case .INODE:
		// A few blocks per transaction, so one write can't fill the log:
		// the inode, the indirect block, bitmap blocks, and 2 blocks of
		// slack for writes that aren't block-aligned.
		max := ((MAXOPBLOCKS - 1 - 1 - 2) / 2) * BSIZE
		i := 0
		for i < n {
			n1 := min(n - i, max)
			begin_op()
			ilock(f.ip)
			r := writei(f.ip, true, addr + uintptr(i), f.off, u32(n1))
			if r > 0 {
				f.off += u32(r)
			}
			iunlock(f.ip)
			end_op()
			if r != n1 {
				break // writei failed
			}
			i += r
		}
		return n if i == n else -1
	}
	panic("filewrite")
}
