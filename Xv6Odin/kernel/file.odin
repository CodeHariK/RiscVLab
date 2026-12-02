package kernel

// Open files: xv6's kernel/file.h and file.c. A file descriptor is an
// index into the process's ofile table; each entry points to a File in
// the system-wide table, which fork and dup share (ref counts them).
//
// So far a file is only a device: the console, through devsw. Files on
// disk (inodes) come in O7, pipes after.

NOFILE :: 16 // open files per process
NFILE :: 100 // open files in the system
NDEV :: 10 // highest major device number

CONSOLE :: 1 // the console's major device number

Filetype :: enum {
	NONE,
	PIPE, // (later)
	INODE, // (O7)
	DEVICE,
}

File :: struct {
	type:     Filetype,
	ref:      int, // how many ofile entries point to it
	readable: bool,
	writable: bool,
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

// One reference fewer; at none, the File is free again.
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
	f.type = .NONE
	release(&ftable.lock)
	// (A pipe or an inode would be let go of here: later, O7.)
}

// Reads up to n bytes into user address `addr`. The bytes read, or -1.
fileread :: proc(f: ^File, addr: uintptr, n: int) -> int {
	if !f.readable || n < 0 {
		return -1
	}
	#partial switch f.type {
	case .DEVICE:
		if f.major < 0 || f.major >= NDEV || devsw[f.major].read == nil {
			return -1
		}
		return devsw[f.major].read(true, addr, n)
	}
	panic("fileread")
}

// Writes n bytes from user address `addr`. The bytes written, or -1.
filewrite :: proc(f: ^File, addr: uintptr, n: int) -> int {
	if !f.writable || n < 0 {
		return -1
	}
	#partial switch f.type {
	case .DEVICE:
		if f.major < 0 || f.major >= NDEV || devsw[f.major].write == nil {
			return -1
		}
		return devsw[f.major].write(true, addr, n)
	}
	panic("filewrite")
}
