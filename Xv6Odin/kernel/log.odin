package kernel

import "base:runtime"

// The log: xv6's kernel/log.c. File system calls change blocks through
// the log, so a crash leaves each call's changes all on the disk or none:
//
//   begin_op()
//   b := bread(...); change b.data; log_write(b); brelse(b)
//   ...
//   end_op()
//
// log_write only notes the block (and pins it in the cache). When the
// last call in progress ends, end_op commits them all together: it copies
// the blocks to the log area, writes the header with their numbers (the
// moment the changes are on the disk), copies them to where they belong,
// and clears the header. At boot, a header that wasn't cleared means a
// commit was cut short: recover_from_log finishes it.
//
// The log on the disk, from sb.logstart:
//   [ header: n, block numbers | block A | block B | ... ]

// The header block's contents; also the log in memory before a commit.
Logheader :: struct {
	n:     i32,
	block: [LOGBLOCKS]i32,
}
#assert(size_of(Logheader) < BSIZE)

Log :: struct {
	lock:        Spinlock,
	start:       i32, // the header's block
	outstanding: int, // file system calls in progress
	committing:  bool, // in commit: wait
	dev:         u32,
	ncommit:     int, // commits so far (sync waits for the next one)
	lh:          Logheader,
}

log: Log

initlog :: proc(dev: u32, sb: ^Superblock) {
	initlock(&log.lock, "log")
	log.start = i32(sb.logstart)
	log.dev = dev
	recover_from_log()
}

// Copies the committed blocks from the log to where they belong.
install_trans :: proc(recovering: bool) {
	for tail in 0 ..< log.lh.n {
		if recovering {
			printk("recovering tail %d dst %d\n", tail, log.lh.block[tail])
		}
		lbuf := bread(log.dev, u32(log.start + tail + 1)) // the log's copy
		dbuf := bread(log.dev, u32(log.lh.block[tail])) // where it goes
		runtime.mem_copy(&dbuf.data, &lbuf.data, BSIZE)
		bwrite(dbuf)
		if !recovering {
			bunpin(dbuf)
		}
		brelse(lbuf)
		brelse(dbuf)
	}
}

// The header from the disk, into log.lh.
read_head :: proc() {
	buf := bread(log.dev, u32(log.start))
	lh := (^Logheader)(&buf.data)
	log.lh.n = lh.n
	for i in 0 ..< log.lh.n {
		log.lh.block[i] = lh.block[i]
	}
	brelse(buf)
}

// log.lh to the header on the disk: with n > 0, the moment a transaction
// commits.
write_head :: proc() {
	buf := bread(log.dev, u32(log.start))
	hb := (^Logheader)(&buf.data)
	hb.n = log.lh.n
	for i in 0 ..< log.lh.n {
		hb.block[i] = log.lh.block[i]
	}
	bwrite(buf)
	brelse(buf)
}

recover_from_log :: proc() {
	read_head()
	install_trans(true) // if a commit was cut short, finish it
	log.lh.n = 0
	write_head() // clear the log
}

// At the start of each file system call: waits while a commit is going
// on, or while this call might not fit in the log.
begin_op :: proc() {
	acquire(&log.lock)
	for {
		if log.committing || int(log.lh.n) + (log.outstanding + 1) * MAXOPBLOCKS > LOGBLOCKS {
			sleep_prepare(&log)
			release(&log.lock)
			sleep()
			acquire(&log.lock)
		} else {
			log.outstanding += 1
			release(&log.lock)
			break
		}
	}
}

// At the end of each file system call: the last one in progress commits.
end_op :: proc() {
	do_commit := false
	acquire(&log.lock)
	log.outstanding -= 1
	if log.committing {
		panic("log.committing")
	}
	if log.outstanding == 0 {
		do_commit = true
		log.committing = true
	} else {
		// begin_op may be waiting for the room this call had kept.
		wakeup(&log)
	}
	release(&log.lock)

	if do_commit {
		// Without holding a lock: commit sleeps (on the disk).
		commit()
		acquire(&log.lock)
		log.committing = false
		log.ncommit += 1
		wakeup(&log)
		release(&log.lock)
	}
}

// Copies the changed blocks from the cache to the log area.
write_log :: proc() {
	for tail in 0 ..< log.lh.n {
		to := bread(log.dev, u32(log.start + tail + 1)) // a log block
		from := bread(log.dev, u32(log.lh.block[tail])) // the cached block
		runtime.mem_copy(&to.data, &from.data, BSIZE)
		bwrite(to)
		brelse(from)
		brelse(to)
	}
}

commit :: proc() {
	if log.lh.n > 0 {
		write_log() // the changed blocks to the log
		write_head() // the header: the real commit
		install_trans(false) // the blocks to where they belong
		log.lh.n = 0
		write_head() // the transaction off the log
	}
}

// sync(): waits until what earlier calls changed is on the disk: for the
// next commit, if one is due.
sys_sync :: proc() -> u64 {
	acquire(&log.lock)
	if log.committing || log.outstanding > 0 {
		n := log.ncommit + 1
		for log.ncommit < n {
			sleep_prepare(&log)
			release(&log.lock)
			sleep()
			acquire(&log.lock)
		}
	}
	release(&log.lock)
	return 0
}

// Instead of bwrite, in a file system call: notes that b changed, and
// keeps it in the cache until the commit writes it. A block changed
// twice in one transaction is logged once.
log_write :: proc(b: ^Buf) {
	acquire(&log.lock)
	if log.lh.n >= LOGBLOCKS {
		panic("too big a transaction")
	}
	if log.outstanding < 1 {
		panic("log_write outside of trans")
	}
	i: i32 = 0
	for i < log.lh.n && log.lh.block[i] != i32(b.blockno) {
		i += 1
	}
	log.lh.block[i] = i32(b.blockno)
	if i == log.lh.n {
		// A new block in the log.
		bpin(b)
		log.lh.n += 1
	}
	release(&log.lock)
}
