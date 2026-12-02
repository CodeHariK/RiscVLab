package kernel

import "base:runtime"

// The file system: xv6's kernel/fs.h and fs.c. Its layout on the disk, in
// BSIZE blocks:
//
//   [ boot | superblock | log | inodes | free bitmap | data blocks ]
//      0         1
//
// mkfs (stock xv6's, which makes fs.img) writes the superblock, which
// says where each part starts. So far the superblock (O7a); the log,
// inodes and directories come in O7b.

FSMAGIC :: 0x10203040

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
	// (O7b: initlog.)
}
