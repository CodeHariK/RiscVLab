package kernel

// Sleep-locks: xv6's kernel/sleeplock.h and sleeplock.c. A lock held for
// a long time (a disk block while the disk reads it, later an inode): a
// process waiting for it sleeps instead of spinning, so it only works in
// a process, and interrupts stay on while it is held.

Sleeplock :: struct {
	locked: bool,
	lk:     Spinlock, // guards locked and pid

	// For debugging:
	name:   string,
	pid:    int, // the process holding it
}

initsleeplock :: proc "contextless" (lk: ^Sleeplock, name: string) {
	initlock(&lk.lk, "sleep lock")
	lk.name = name
	lk.locked = false
	lk.pid = 0
}

acquiresleep :: proc(lk: ^Sleeplock) {
	acquire(&lk.lk)
	for lk.locked {
		sleep_prepare(lk)
		release(&lk.lk)
		sleep()
		acquire(&lk.lk)
	}
	lk.locked = true
	lk.pid = myproc().pid
	release(&lk.lk)
}

releasesleep :: proc(lk: ^Sleeplock) {
	acquire(&lk.lk)
	lk.locked = false
	lk.pid = 0
	wakeup(lk)
	release(&lk.lk)
}

// Does this process hold it?
holdingsleep :: proc(lk: ^Sleeplock) -> bool {
	acquire(&lk.lk)
	r := lk.locked && lk.pid == myproc().pid
	release(&lk.lk)
	return r
}
