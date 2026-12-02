package kernel

// The buffer cache: xv6's kernel/buf.h and bio.c. NBUF copies of disk
// blocks in memory, so blocks used often aren't read again, and the one
// place where processes using the same block meet: a block's Buf has a
// sleep-lock, so only one process at a time uses it.
//
//   b := bread(dev, blockno)   the block, locked (read from disk if needed)
//   ... b.data ...
//   bwrite(b)                  after changing it (only the log does)
//   brelse(b)                  done: don't use b after this

BSIZE :: 1024 // bytes per block

Buf :: struct {
	valid:   bool, // has the block been read from disk?
	disk:    bool, // does the disk have it (a read or write in flight)?
	dev:     u32,
	blockno: u32,
	lock:    Sleeplock,
	refcnt:  u32,
	prev:    ^Buf, // the list, most recently used first
	next:    ^Buf,
	data:    [BSIZE]u8,
}

bcache: struct {
	lock: Spinlock,
	buf:  [NBUF]Buf,
	// Every Buf in a circular list through prev / next, by how recently
	// it was used: head.next the most recent, head.prev the least.
	head: Buf,
}

binit :: proc "contextless" () {
	initlock(&bcache.lock, "bcache")
	bcache.head.prev = &bcache.head
	bcache.head.next = &bcache.head
	for &b in bcache.buf {
		b.next = bcache.head.next
		b.prev = &bcache.head
		initsleeplock(&b.lock, "buffer")
		bcache.head.next.prev = &b
		bcache.head.next = &b
	}
}

// The Buf for block `blockno` of `dev`, locked: the cached one, or else
// the least recently used Buf no one holds, not yet valid.
bget :: proc(dev: u32, blockno: u32) -> ^Buf {
	acquire(&bcache.lock)
	// Cached already?
	for b := bcache.head.next; b != &bcache.head; b = b.next {
		if b.dev == dev && b.blockno == blockno {
			b.refcnt += 1
			release(&bcache.lock)
			acquiresleep(&b.lock)
			return b
		}
	}
	// No: reuse the least recently used free one.
	for b := bcache.head.prev; b != &bcache.head; b = b.prev {
		if b.refcnt == 0 {
			b.dev = dev
			b.blockno = blockno
			b.valid = false
			b.refcnt = 1
			release(&bcache.lock)
			acquiresleep(&b.lock)
			return b
		}
	}
	panic("bget: no buffers")
}

// A locked Buf holding block `blockno` of `dev`.
bread :: proc(dev: u32, blockno: u32) -> ^Buf {
	b := bget(dev, blockno)
	if !b.valid {
		virtio_disk_rw(b, false)
		b.valid = true
	}
	return b
}

// Writes b's data to the disk. b must be locked.
bwrite :: proc(b: ^Buf) {
	if !holdingsleep(&b.lock) {
		panic("bwrite")
	}
	virtio_disk_rw(b, true)
}

// Done with a locked Buf: unlocked, and to the front of the list.
brelse :: proc(b: ^Buf) {
	if !holdingsleep(&b.lock) {
		panic("brelse")
	}
	releasesleep(&b.lock)

	acquire(&bcache.lock)
	b.refcnt -= 1
	if b.refcnt == 0 {
		// No one is waiting for it: it becomes the most recently used.
		b.next.prev = b.prev
		b.prev.next = b.next
		b.next = bcache.head.next
		b.prev = &bcache.head
		bcache.head.next.prev = b
		bcache.head.next = b
	}
	release(&bcache.lock)
}

// Keeps a Buf in the cache (the log, until it has written the block).
bpin :: proc(b: ^Buf) {
	acquire(&bcache.lock)
	b.refcnt += 1
	release(&bcache.lock)
}

bunpin :: proc(b: ^Buf) {
	acquire(&bcache.lock)
	b.refcnt -= 1
	release(&bcache.lock)
}
