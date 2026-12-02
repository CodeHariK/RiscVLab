package kernel

import "base:runtime"

// The file system: xv6's kernel/fs.h and fs.c. Its layout on the disk, in
// BSIZE blocks:
//
//   [ boot | superblock | log | inodes | free bitmap | data blocks ]
//      0         1
//
// mkfs (stock xv6's, which makes fs.img) writes the superblock, which
// says where each part starts.
//
// In layers, each using the one below:
//   blocks       allocating and freeing data blocks (balloc, bfree)
//   inodes       a file's type, size and blocks (iget, ilock, readi, writei)
//   directories  a directory is a file of Dirent (dirlookup, dirlink)
//   paths        "/a/b" to an inode (namei, nameiparent)
// under them the log (log.odin) and the buffer cache (bio.odin).

FSMAGIC :: 0x10203040
ROOTINO :: 1 // the root directory's inode number
NINODE :: 50 // inodes in use at once (the inode table)

NDIRECT :: 12 // block numbers in an inode
NINDIRECT :: BSIZE / size_of(u32) // block numbers in its indirect block
MAXFILE :: NDIRECT + NINDIRECT // a file's most blocks
NLINK_MAX :: 32767 // nlink is an i16

// Inode types.
T_DIR :: 1 // a directory
T_FILE :: 2 // a file
T_DEVICE :: 3 // a device

// An inode on the disk.
Dinode :: struct {
	type:  i16, // 0: free
	major: i16, // T_DEVICE: the major device number
	minor: i16,
	nlink: i16, // directory entries naming it
	size:  u32, // bytes
	addrs: [NDIRECT + 1]u32, // data blocks: NDIRECT, then the indirect block
}
#assert(size_of(Dinode) == 64)

IPB :: BSIZE / size_of(Dinode) // inodes per block

// The block holding inode `inum`.
iblock :: #force_inline proc(inum: u32) -> u32 {
	return inum / IPB + sb.inodestart
}

BPB :: BSIZE * 8 // bitmap bits per block

// The bitmap block holding block b's bit.
bblock :: #force_inline proc(b: u32) -> u32 {
	return b / BPB + sb.bmapstart
}

// A directory entry; inum 0 is a free one.
DIRSIZ :: 14
Dirent :: struct {
	inum: u16,
	name: [DIRSIZ]u8, // ends at a 0, or at DIRSIZ
}
#assert(size_of(Dirent) == 16)

// An inode in memory.
Inode :: struct {
	dev:   u32,
	inum:  u32,
	ref:   int, // pointers to it (open files, current directories)
	lock:  Sleeplock, // guards everything below
	valid: bool, // read from the disk yet?
	// A copy of the Dinode:
	type:  i16,
	major: i16,
	minor: i16,
	nlink: i16,
	size:  u32,
	addrs: [NDIRECT + 1]u32,
}

// fstat's answer (xv6's stat.h).
Stat :: struct {
	dev:   i32, // the file system's disk
	ino:   u32, // the inode number
	type:  i16,
	nlink: i16,
	size:  u64, // bytes
}

Superblock :: struct {
	magic:      u32, // FSMAGIC
	size:       u32, // the image's size (blocks)
	nblocks:    u32, // data blocks
	ninodes:    u32, // inodes
	nlog:       u32, // log blocks
	logstart:   u32, // the first log block
	inodestart: u32, // the first inode block
	bmapstart:  u32, // the first free-bitmap block
}

// There is one disk: its superblock, read once at boot.
sb: Superblock

// Reads the superblock of `dev` into `sb`.
readsb :: proc(dev: u32, sb: ^Superblock) {
	bp := bread(dev, 1)
	runtime.mem_copy(sb, &bp.data, size_of(Superblock))
	brelse(bp)
}

// Sets the file system up, from the first process (forkret): reading the
// disk sleeps, which only a process can do.
fsinit :: proc(dev: u32) {
	readsb(dev, &sb)
	if sb.magic != FSMAGIC {
		panic("invalid file system")
	}
	when TRACE {
		printk("fs: %d blocks, %d data, %d inodes, %d log at %d, inodes at %d, bitmap at %d\n",
			sb.size, sb.nblocks, sb.ninodes, sb.nlog, sb.logstart, sb.inodestart, sb.bmapstart)
	}
	initlog(dev, &sb)
	ireclaim(dev)
}

// Blocks.

// Zeroes block bno (through the log).
bzero :: proc(dev: u32, bno: u32) {
	bp := bread(dev, bno)
	runtime.memset(&bp.data, 0, BSIZE)
	log_write(bp)
	brelse(bp)
}

// A free block, now marked used in the bitmap, zeroed; 0 if the disk is
// full.
balloc :: proc(dev: u32) -> u32 {
	for b: u32 = 0; b < sb.size; b += BPB {
		bp := bread(dev, bblock(b))
		for bi: u32 = 0; bi < BPB && b + bi < sb.size; bi += 1 {
			m := u8(1 << (bi % 8))
			if bp.data[bi / 8] & m == 0 {
				// Free: mark it used.
				bp.data[bi / 8] |= m
				log_write(bp)
				brelse(bp)
				bzero(dev, b + bi)
				return b + bi
			}
		}
		brelse(bp)
	}
	printk("balloc: out of blocks\n")
	return 0
}

// Marks block b free in the bitmap.
bfree :: proc(dev: u32, b: u32) {
	bp := bread(dev, bblock(b))
	bi := b % BPB
	m := u8(1 << (bi % 8))
	if bp.data[bi / 8] & m == 0 {
		panic("freeing free block")
	}
	bp.data[bi / 8] &~= m
	log_write(bp)
	brelse(bp)
}

// Inodes.
//
// An inode is a file without a name: its type, size, link count and
// blocks. The disk holds them in a row from sb.inodestart, numbered by
// position. The kernel keeps those in use in the inode table (itable), with
// what isn't on the disk: ref and valid. An inode goes through:
//
//   allocated   its type on the disk isn't 0 (ialloc; iput frees it when
//               the last reference and the last link are gone)
//   in the table   ref > 0: iget finds or makes the entry; iput drops it
//   valid       the copy is read from the disk (ilock)
//   locked      only while locked may code look at or change it
//
//   ip := iget(dev, inum)
//   ilock(ip)
//   ... ip.size, ip.type ...
//   iunlock(ip)
//   iput(ip)
//
// iget and ilock are separate so an open file can keep a reference for a
// long time and lock the inode only for each read. itable.lock guards
// ref, dev and inum (which entry is which); ip.lock everything else.

itable: struct {
	lock:  Spinlock,
	inode: [NINODE]Inode,
}

iinit :: proc "contextless" () {
	initlock(&itable.lock, "itable")
	for &ip in itable.inode {
		initsleeplock(&ip.lock, "inode")
	}
}

// A free inode on `dev`, now of type `type`: unlocked, referenced; nil if
// there is none.
ialloc :: proc(dev: u32, type: i16) -> ^Inode {
	for inum: u32 = 1; inum < sb.ninodes; inum += 1 {
		bp := bread(dev, iblock(inum))
		dip := &(^[IPB]Dinode)(&bp.data)[inum % IPB]
		if dip.type == 0 {
			// Free: allocated, on the disk.
			dip^ = {}
			dip.type = type
			log_write(bp)
			brelse(bp)
			return iget(dev, inum)
		}
		brelse(bp)
	}
	printk("ialloc: no inodes\n")
	return nil
}

// Copies ip to the disk, after any change to a field the disk holds.
// ip must be locked.
iupdate :: proc(ip: ^Inode) {
	bp := bread(ip.dev, iblock(ip.inum))
	dip := &(^[IPB]Dinode)(&bp.data)[ip.inum % IPB]
	dip.type = ip.type
	dip.major = ip.major
	dip.minor = ip.minor
	dip.nlink = ip.nlink
	dip.size = ip.size
	dip.addrs = ip.addrs
	log_write(bp)
	brelse(bp)
}

// The table's entry for inode `inum` of `dev`, referenced: neither locked
// nor read from the disk.
iget :: proc(dev: u32, inum: u32) -> ^Inode {
	acquire(&itable.lock)
	// In the table already?
	empty: ^Inode
	for &ip in itable.inode {
		if ip.ref > 0 && ip.dev == dev && ip.inum == inum {
			ip.ref += 1
			release(&itable.lock)
			return &ip
		}
		if empty == nil && ip.ref == 0 {
			empty = &ip
		}
	}
	// No: a free entry.
	if empty == nil {
		panic("iget: no inodes")
	}
	ip := empty
	ip.dev = dev
	ip.inum = inum
	ip.ref = 1
	ip.valid = false
	release(&itable.lock)
	return ip
}

// One more reference to ip.
idup :: proc(ip: ^Inode) -> ^Inode {
	acquire(&itable.lock)
	ip.ref += 1
	release(&itable.lock)
	return ip
}

// Locks ip, reading it from the disk if it isn't yet.
ilock :: proc(ip: ^Inode) {
	if ip == nil || ip.ref < 1 {
		panic("ilock")
	}
	acquiresleep(&ip.lock)
	if !ip.valid {
		bp := bread(ip.dev, iblock(ip.inum))
		dip := &(^[IPB]Dinode)(&bp.data)[ip.inum % IPB]
		ip.type = dip.type
		ip.major = dip.major
		ip.minor = dip.minor
		ip.nlink = dip.nlink
		ip.size = dip.size
		ip.addrs = dip.addrs
		brelse(bp)
		ip.valid = true
		if ip.type == 0 {
			panic("ilock: no type")
		}
	}
}

iunlock :: proc(ip: ^Inode) {
	if ip == nil || !holdingsleep(&ip.lock) || ip.ref < 1 {
		panic("iunlock")
	}
	releasesleep(&ip.lock)
}

// Marks inode `inum` free on the disk.
ifree :: proc(dev: u32, inum: u32) {
	bp := bread(dev, iblock(inum))
	dip := &(^[IPB]Dinode)(&bp.data)[inum % IPB]
	dip.type = 0
	log_write(bp)
	brelse(bp)
}

// Drops a reference to ip. The last one frees the table entry; if no
// directory names the inode either, its blocks and the inode itself are
// freed on the disk. So iput must be inside a transaction.
iput :: proc(ip: ^Inode) {
	acquire(&itable.lock)
	// The last reference to an unlinked inode? dev and inum are kept
	// before ref goes to 0: then iget may reuse the entry.
	last := ip.ref == 1 && ip.valid && ip.nlink == 0
	dev := ip.dev
	inum := ip.inum
	if last {
		// ref is 1: no other process can have it locked.
		acquiresleep(&ip.lock)
		release(&itable.lock)
		itrunc(ip) // its blocks (its type stays on the disk for now)
		ip.valid = false
		releasesleep(&ip.lock)
		acquire(&itable.lock)
	}
	ip.ref -= 1
	release(&itable.lock)
	if last {
		ifree(dev, inum) // its type cleared: the inode is free
	}
}

// Unlock, then put.
iunlockput :: proc(ip: ^Inode) {
	iunlock(ip)
	iput(ip)
}

// At boot: frees inodes no directory names that are still allocated
// (a crash came between the last unlink and the last close).
ireclaim :: proc(dev: u32) {
	for inum: u32 = 1; inum < sb.ninodes; inum += 1 {
		ip: ^Inode
		bp := bread(dev, iblock(inum))
		dip := &(^[IPB]Dinode)(&bp.data)[inum % IPB]
		if dip.type != 0 && dip.nlink == 0 {
			printk("ireclaim: orphaned inode %d\n", inum)
			ip = iget(dev, inum)
		}
		brelse(bp)
		if ip != nil {
			begin_op()
			ilock(ip)
			iunlock(ip)
			iput(ip)
			end_op()
		}
	}
}

// Inode contents: the first NDIRECT block numbers are in ip.addrs, the
// next NINDIRECT in the block ip.addrs[NDIRECT].

// The disk block holding block bn of ip, allocated if it has none yet; 0
// if the disk is full.
bmap :: proc(ip: ^Inode, bn: u32) -> u32 {
	bn := bn
	if bn < NDIRECT {
		addr := ip.addrs[bn]
		if addr == 0 {
			addr = balloc(ip.dev)
			if addr == 0 {
				return 0
			}
			ip.addrs[bn] = addr
		}
		return addr
	}
	bn -= NDIRECT
	if bn < NINDIRECT {
		// The indirect block, allocated if needed.
		addr := ip.addrs[NDIRECT]
		if addr == 0 {
			addr = balloc(ip.dev)
			if addr == 0 {
				return 0
			}
			ip.addrs[NDIRECT] = addr
		}
		bp := bread(ip.dev, addr)
		a := (^[NINDIRECT]u32)(&bp.data)
		addr = a[bn]
		if addr == 0 {
			addr = balloc(ip.dev)
			if addr != 0 {
				a[bn] = addr
				log_write(bp)
			}
		}
		brelse(bp)
		return addr
	}
	panic("bmap: out of range")
}

// Frees ip's blocks: size 0. ip must be locked.
itrunc :: proc(ip: ^Inode) {
	for i in 0 ..< NDIRECT {
		if ip.addrs[i] != 0 {
			bfree(ip.dev, ip.addrs[i])
			ip.addrs[i] = 0
		}
	}
	if ip.addrs[NDIRECT] != 0 {
		bp := bread(ip.dev, ip.addrs[NDIRECT])
		a := (^[NINDIRECT]u32)(&bp.data)
		for j in 0 ..< NINDIRECT {
			if a[j] != 0 {
				bfree(ip.dev, a[j])
			}
		}
		brelse(bp)
		bfree(ip.dev, ip.addrs[NDIRECT])
		ip.addrs[NDIRECT] = 0
	}
	ip.size = 0
	iupdate(ip)
}

// ip's Stat. ip must be locked.
stati :: proc(ip: ^Inode, st: ^Stat) {
	st.dev = i32(ip.dev)
	st.ino = ip.inum
	st.type = ip.type
	st.nlink = ip.nlink
	st.size = u64(ip.size)
}

// Reads n bytes of ip from offset `off` to `dst` (a user address if
// `user`). The bytes read (fewer at the end of the file), or -1. ip must
// be locked.
readi :: proc(ip: ^Inode, user: bool, dst: uintptr, off: u32, n: u32) -> int {
	off := off
	n := n
	dst := dst
	if off > ip.size || off + n < off {
		return 0
	}
	if off + n > ip.size {
		n = ip.size - off
	}
	tot: u32 = 0
	for tot < n {
		addr := bmap(ip, off / BSIZE)
		if addr == 0 {
			break
		}
		bp := bread(ip.dev, addr)
		m := min(n - tot, BSIZE - off % BSIZE)
		if either_copyout(user, dst, &bp.data[off % BSIZE], uintptr(m)) == -1 {
			brelse(bp)
			return -1
		}
		brelse(bp)
		tot += m
		off += m
		dst += uintptr(m)
	}
	return int(tot)
}

// Writes n bytes from `src` (a user address if `user`) to ip at offset
// `off`, growing it if needed. The bytes written: fewer than n is an
// error. ip must be locked.
writei :: proc(ip: ^Inode, user: bool, src: uintptr, off: u32, n: u32) -> int {
	off := off
	src := src
	if off > ip.size || off + n < off {
		return -1
	}
	if off + n > MAXFILE * BSIZE {
		return -1
	}
	tot: u32 = 0
	for tot < n {
		addr := bmap(ip, off / BSIZE)
		if addr == 0 {
			break
		}
		bp := bread(ip.dev, addr)
		m := min(n - tot, BSIZE - off % BSIZE)
		if either_copyin(&bp.data[off % BSIZE], user, src, uintptr(m)) == -1 {
			// The block may have changed in part: log it.
			log_write(bp)
			brelse(bp)
			break
		}
		log_write(bp)
		brelse(bp)
		tot += m
		off += m
		src += uintptr(m)
	}
	if off > ip.size {
		ip.size = off
	}
	// Write the inode back even if the size is the same: bmap may have
	// added a block to ip.addrs.
	iupdate(ip)
	return int(tot)
}

// Directories.

// Does path element `s` name directory entry `name`? (At most DIRSIZ
// bytes count, as with strncmp.)
namecmp :: proc(s: string, name: ^[DIRSIZ]u8) -> bool {
	length := 0
	for length < DIRSIZ && name[length] != 0 {
		length += 1
	}
	return s[:min(len(s), DIRSIZ)] == string(name[:length])
}

// The entry `name` in directory dp, referenced (not locked), and its byte
// offset in dp (into poff, unless nil); nil if there is none.
dirlookup :: proc(dp: ^Inode, name: string, poff: ^u32) -> ^Inode {
	if dp.type != T_DIR {
		panic("dirlookup not DIR")
	}
	de: Dirent
	for off: u32 = 0; off < dp.size; off += size_of(de) {
		if readi(dp, false, uintptr(&de), off, size_of(de)) != size_of(de) {
			panic("dirlookup read")
		}
		if de.inum == 0 {
			continue
		}
		if namecmp(name, &de.name) {
			if poff != nil {
				poff^ = off
			}
			return iget(dp.dev, u32(de.inum))
		}
	}
	return nil
}

// Adds the entry (name, inum) to directory dp: in a free one, or at the
// end. 0, or -1 if the name is there already or the disk is full.
dirlink :: proc(dp: ^Inode, name: string, inum: u32) -> int {
	// Not there yet?
	ip := dirlookup(dp, name, nil)
	if ip != nil {
		iput(ip)
		return -1
	}
	// A free entry, or the end.
	de: Dirent
	off: u32 = 0
	for ; off < dp.size; off += size_of(de) {
		if readi(dp, false, uintptr(&de), off, size_of(de)) != size_of(de) {
			panic("dirlink read")
		}
		if de.inum == 0 {
			break
		}
	}
	de.name = {}
	copy(de.name[:], name) // at most DIRSIZ bytes, as strncpy
	de.inum = u16(inum)
	if writei(dp, false, uintptr(&de), off, size_of(de)) != size_of(de) {
		return -1
	}
	return 0
}

// Paths.

// The first element of `path` (at most DIRSIZ bytes of it) and what
// follows, without the slashes around it:
//   skipelem("a/bb/c") = "a", "bb/c"
//   skipelem("///a//bb") = "a", "bb"
//   skipelem("a") = "a", ""
//   skipelem("") = skipelem("////"): ok false, no element
skipelem :: proc(path: string) -> (name: string, rest: string, ok: bool) {
	i := 0
	for i < len(path) && path[i] == '/' {
		i += 1
	}
	if i == len(path) {
		return "", "", false
	}
	start := i
	for i < len(path) && path[i] != '/' {
		i += 1
	}
	name = path[start:i]
	if len(name) > DIRSIZ {
		name = name[:DIRSIZ]
	}
	for i < len(path) && path[i] == '/' {
		i += 1
	}
	return name, path[i:], true
}

// The inode `path` names, referenced; with `parent`, its directory's
// instead, and the last element as `name` (a slice of path). nil if there
// is none. Inside a transaction: it calls iput.
namex :: proc(path: string, parent: bool) -> (ip: ^Inode, name: string) {
	path := path
	if len(path) > 0 && path[0] == '/' {
		ip = iget(ROOTDEV, ROOTINO)
	} else {
		ip = idup(myproc().cwd)
	}
	for {
		elem, rest, ok := skipelem(path)
		if !ok {
			break
		}
		name = elem
		path = rest
		ilock(ip)
		if ip.type != T_DIR || ip.nlink == 0 {
			iunlockput(ip)
			return nil, ""
		}
		if parent && len(path) == 0 {
			// Stop a level early.
			iunlock(ip)
			return ip, name
		}
		next := dirlookup(ip, name, nil)
		if next == nil {
			iunlockput(ip)
			return nil, ""
		}
		iunlockput(ip)
		ip = next
	}
	if parent {
		iput(ip)
		return nil, ""
	}
	return ip, name
}

namei :: proc(path: string) -> ^Inode {
	ip, _ := namex(path, false)
	return ip
}

nameiparent :: proc(path: string) -> (ip: ^Inode, name: string) {
	return namex(path, true)
}
