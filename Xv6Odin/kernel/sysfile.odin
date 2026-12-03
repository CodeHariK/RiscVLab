package kernel

// The file system calls: xv6's kernel/sysfile.c.
// Each call that may change the disk runs inside begin_op / end_op.

O_RDONLY :: 0x000 // open's modes (xv6's fcntl.h)
O_WRONLY :: 0x001
O_RDWR :: 0x002
O_CREATE :: 0x200
O_TRUNC :: 0x400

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

// fstat(fd, &st)
sys_fstat :: proc() -> u64 {
	st := argaddr(1)
	_, f, ok := argfd(0)
	if !ok {
		return ERROR
	}
	return u64(filestat(f, st))
}

// link(old, new): `new` names the same inode as `old` (not a directory).
sys_link :: proc() -> u64 {
	old_buf, new_buf: [MAXPATH]u8
	old, ok1 := argstr(0, old_buf[:])
	new, ok2 := argstr(1, new_buf[:])
	if !ok1 || !ok2 {
		return ERROR
	}
	begin_op()
	ip := namei(old)
	if ip == nil {
		end_op()
		return ERROR
	}
	ilock(ip)
	if ip.type == T_DIR || ip.nlink >= NLINK_MAX {
		iunlockput(ip)
		end_op()
		return ERROR
	}
	// One link more, before the new entry exists: a crash in between
	// leaves an extra count, not an entry to a freed inode.
	ip.nlink += 1
	iupdate(ip)
	iunlock(ip)

	dp, name := nameiparent(new)
	linked := false
	if dp != nil {
		ilock(dp)
		// dp may have been unlinked meanwhile (create checks the same).
		linked = dp.nlink != 0 && dp.dev == ip.dev && dirlink(dp, name, ip.inum) == 0
		iunlockput(dp)
	}
	if !linked {
		// Undo the count.
		ilock(ip)
		ip.nlink -= 1
		iupdate(ip)
		iunlockput(ip)
		end_op()
		return ERROR
	}
	iput(ip)
	end_op()
	return 0
}

// Is directory dp empty but for "." and ".."?
isdirempty :: proc(dp: ^Inode) -> bool {
	de: Dirent
	for off: u32 = 2 * size_of(de); off < dp.size; off += size_of(de) {
		if readi(dp, false, uintptr(&de), off, size_of(de)) != size_of(de) {
			panic("isdirempty: readi")
		}
		if de.inum != 0 {
			return false
		}
	}
	return true
}

// unlink(path): removes the directory entry (a directory must be empty);
// the inode goes when its last link and last reference do.
sys_unlink :: proc() -> u64 {
	path_buf: [MAXPATH]u8
	path, ok := argstr(0, path_buf[:])
	if !ok {
		return ERROR
	}
	begin_op()
	dp, name := nameiparent(path)
	if dp == nil {
		end_op()
		return ERROR
	}
	ilock(dp)
	off: u32
	ip: ^Inode
	// Not "." or "..".
	if name != "." && name != ".." {
		ip = dirlookup(dp, name, &off)
	}
	if ip == nil {
		iunlockput(dp)
		end_op()
		return ERROR
	}
	ilock(ip)
	if ip.nlink < 1 {
		panic("unlink: nlink < 1")
	}
	if ip.type == T_DIR && !isdirempty(ip) {
		iunlockput(ip)
		iunlockput(dp)
		end_op()
		return ERROR
	}
	// The entry off (inum 0).
	de: Dirent
	if writei(dp, false, uintptr(&de), off, size_of(de)) != size_of(de) {
		panic("unlink: writei")
	}
	if ip.type == T_DIR {
		dp.nlink -= 1 // its ".." is gone
		iupdate(dp)
	}
	iunlockput(dp)
	ip.nlink -= 1
	iupdate(ip)
	iunlockput(ip)
	end_op()
	return 0
}

// A new inode of `type` named `path`, locked; for T_FILE an existing file
// or device of that name will do. nil if it can't be made. Inside a
// transaction.
create :: proc(path: string, type: i16, major: i16, minor: i16) -> ^Inode {
	dp, name := nameiparent(path)
	if dp == nil {
		return nil
	}
	ilock(dp)
	// dp may have been unlinked; and a new directory's ".." would push
	// dp.nlink past its maximum.
	if dp.nlink == 0 || (type == T_DIR && dp.nlink >= NLINK_MAX) {
		iunlockput(dp)
		return nil
	}
	ip := dirlookup(dp, name, nil)
	if ip != nil {
		// There already.
		iunlockput(dp)
		ilock(ip)
		if type == T_FILE && (ip.type == T_FILE || ip.type == T_DEVICE) {
			return ip
		}
		iunlockput(ip)
		return nil
	}
	ip = ialloc(dp.dev, type)
	if ip == nil {
		iunlockput(dp)
		return nil
	}
	ilock(ip)
	ip.major = major
	ip.minor = minor
	ip.nlink = 1
	iupdate(ip)

	// A directory gets "." and ".." (no nlink for ".": a count that
	// would point to itself).
	made := type != T_DIR || (dirlink(ip, ".", ip.inum) == 0 && dirlink(ip, "..", dp.inum) == 0)
	made = made && dirlink(dp, name, ip.inum) == 0
	if !made {
		// Free it again.
		ip.nlink = 0
		iupdate(ip)
		iunlockput(ip)
		iunlockput(dp)
		return nil
	}
	if type == T_DIR {
		dp.nlink += 1 // for the new ".."
		iupdate(dp)
	}
	iunlockput(dp)
	return ip
}

// open(path, mode): a file descriptor; O_CREATE makes the file, O_TRUNC
// empties it.
sys_open :: proc() -> u64 {
	omode := argint(1)
	path_buf: [MAXPATH]u8
	path, ok := argstr(0, path_buf[:])
	if !ok {
		return ERROR
	}
	begin_op()
	ip: ^Inode
	if omode & O_CREATE != 0 {
		ip = create(path, T_FILE, 0, 0)
		if ip == nil {
			end_op()
			return ERROR
		}
	} else {
		ip = namei(path)
		if ip == nil {
			end_op()
			return ERROR
		}
		ilock(ip)
		// A directory only for reading.
		if ip.type == T_DIR && omode != O_RDONLY {
			iunlockput(ip)
			end_op()
			return ERROR
		}
	}
	if ip.type == T_DEVICE && (ip.major < 0 || ip.major >= NDEV) {
		iunlockput(ip)
		end_op()
		return ERROR
	}
	f := filealloc()
	fd := fdalloc(f) if f != nil else -1
	if fd < 0 {
		if f != nil {
			fileclose(f)
		}
		iunlockput(ip)
		end_op()
		return ERROR
	}
	if ip.type == T_DEVICE {
		f.type = .DEVICE
		f.major = int(ip.major)
	} else {
		f.type = .INODE
		f.off = 0
	}
	f.ip = ip
	f.readable = omode & O_WRONLY == 0
	f.writable = omode & O_WRONLY != 0 || omode & O_RDWR != 0
	if omode & O_TRUNC != 0 && ip.type == T_FILE {
		itrunc(ip)
	}
	iunlock(ip)
	end_op()
	return u64(fd)
}

// mkdir(path)
sys_mkdir :: proc() -> u64 {
	path_buf: [MAXPATH]u8
	begin_op()
	path, ok := argstr(0, path_buf[:])
	ip := create(path, T_DIR, 0, 0) if ok else nil
	if ip == nil {
		end_op()
		return ERROR
	}
	iunlockput(ip)
	end_op()
	return 0
}

// mknod(path, major, minor): a device file.
sys_mknod :: proc() -> u64 {
	path_buf: [MAXPATH]u8
	begin_op()
	major := i16(argint(1))
	minor := i16(argint(2))
	path, ok := argstr(0, path_buf[:])
	ip := create(path, T_DEVICE, major, minor) if ok else nil
	if ip == nil {
		end_op()
		return ERROR
	}
	iunlockput(ip)
	end_op()
	return 0
}

// chdir(path)
sys_chdir :: proc() -> u64 {
	p := myproc()
	path_buf: [MAXPATH]u8
	begin_op()
	path, ok := argstr(0, path_buf[:])
	ip := namei(path) if ok else nil
	if ip == nil {
		end_op()
		return ERROR
	}
	ilock(ip)
	if ip.type != T_DIR {
		iunlockput(ip)
		end_op()
		return ERROR
	}
	iunlock(ip)
	iput(p.cwd)
	end_op()
	p.cwd = ip
	return 0
}

// pipe(&fds): two file descriptors, fds[0] to read, fds[1] to write (two
// 32-bit ints).
sys_pipe :: proc() -> u64 {
	p := myproc()
	fdarray := argaddr(0)
	rf, wf, ok := pipealloc()
	if !ok {
		return ERROR
	}
	fd0 := fdalloc(rf)
	fd1 := fdalloc(wf) if fd0 >= 0 else -1
	if fd1 < 0 {
		if fd0 >= 0 {
			p.ofile[fd0] = nil
		}
		fileclose(rf)
		fileclose(wf)
		return ERROR
	}
	fds := [2]i32{i32(fd0), i32(fd1)}
	if copyout(p.pagetable, p.sz, fdarray, &fds, size_of(fds)) < 0 {
		p.ofile[fd0] = nil
		p.ofile[fd1] = nil
		fileclose(rf)
		fileclose(wf)
		return ERROR
	}
	return 0
}

// exec(path, argv): argv is a user array of string pointers ending in 0.
// Each string is copied into a page of its own until kexec has put them on
// the new stack. Doesn't return on success (the new program runs).
sys_exec :: proc() -> u64 {
	path_buf: [MAXPATH]u8
	path, ok := argstr(0, path_buf[:])
	if !ok {
		return ERROR
	}
	uargv := argaddr(1)
	pages: [MAXARG]rawptr
	argv: [MAXARG]string
	argc := 0
	defer {
		for page in pages[:argc] {
			kfree(page)
		}
	}
	for {
		if argc >= MAXARG {
			return ERROR
		}
		uarg, fetched := fetchaddr(uargv + uintptr(argc) * size_of(u64))
		if !fetched {
			return ERROR
		}
		if uarg == 0 {
			break
		}
		page := kalloc()
		if page == nil {
			return ERROR
		}
		pages[argc] = page
		argc += 1
		arg, got := fetchstr(uintptr(uarg), ([^]u8)(page)[:PGSIZE])
		if !got {
			return ERROR
		}
		argv[argc - 1] = arg
	}
	return u64(kexec(path, argv[:argc]))
}
