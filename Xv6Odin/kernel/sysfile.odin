package kernel

// The file system calls: xv6's kernel/sysfile.c. For now those on open
// file descriptors: read, write, close, dup. (open, mknod and the rest
// come with the file system, O7.)

// The nth argument as a file descriptor of this process, and its File.
// ok is false if it isn't an open one.
argfd :: proc(n: int) -> (fd: int, f: ^File, ok: bool) {
	fd = argint(n)
	if fd < 0 || fd >= NOFILE {
		return
	}
	f = myproc().ofile[fd]
	return fd, f, f != nil
}

// The lowest free file descriptor, now pointing to f (taking the
// caller's reference); -1 if there is none.
fdalloc :: proc(f: ^File) -> int {
	p := myproc()
	for fd in 0 ..< NOFILE {
		if p.ofile[fd] == nil {
			p.ofile[fd] = f
			return fd
		}
	}
	return -1
}

// dup(fd): a second descriptor for the same open file.
sys_dup :: proc() -> u64 {
	_, f, ok := argfd(0)
	if !ok {
		return ERROR
	}
	fd := fdalloc(f)
	if fd < 0 {
		return ERROR
	}
	filedup(f)
	return u64(fd)
}

// read(fd, buf, n): the bytes read; 0 at the end.
sys_read :: proc() -> u64 {
	addr := argaddr(1)
	n := argint(2)
	_, f, ok := argfd(0)
	if !ok {
		return ERROR
	}
	return u64(fileread(f, addr, n))
}

// write(fd, buf, n): the bytes written.
sys_write :: proc() -> u64 {
	addr := argaddr(1)
	n := argint(2)
	_, f, ok := argfd(0)
	if !ok {
		return ERROR
	}
	return u64(filewrite(f, addr, n))
}

// close(fd)
sys_close :: proc() -> u64 {
	fd, f, ok := argfd(0)
	if !ok {
		return ERROR
	}
	myproc().ofile[fd] = nil
	fileclose(f)
	return 0
}
