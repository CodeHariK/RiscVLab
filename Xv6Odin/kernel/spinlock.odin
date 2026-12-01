package kernel

import "base:intrinsics"

// Mutual exclusion spin locks: xv6's kernel/spinlock.c.
//
// A hart takes a lock by atomically swapping a 1 into `locked`: if what it
// got back was 0, the lock was free and is now its; if 1, someone holds it,
// and it tries again (spins). Interrupts stay off while a lock is held, so
// an interrupt handler on the same hart can't try to take it too (it would
// spin for ever).

Spinlock :: struct {
	locked: u32, // 0: free, 1: held
	name:   string, // for debugging
	cpu:    ^Cpu, // the hart holding it
}

initlock :: proc "contextless" (lk: ^Spinlock, name: string) {
	lk.name = name
	lk.locked = 0
	lk.cpu = nil
}

// Takes the lock, spinning until it is free.
acquire :: proc(lk: ^Spinlock) {
	push_off() // interrupts off, so a handler on this hart can't deadlock
	if holding(lk) {
		panic("acquire")
	}
	// An atomic swap, `amoswap.w.aq`: the .aq (acquire) keeps the critical
	// section's loads and stores from moving before it.
	for intrinsics.atomic_exchange_explicit(&lk.locked, 1, .Acquire) != 0 {
	}
	lk.cpu = mycpu()
}

// Releases the lock.
release :: proc(lk: ^Spinlock) {
	if !holding(lk) {
		panic("release")
	}
	lk.cpu = nil
	// One store, with a fence before it (release): everything done in the
	// critical section is visible before the lock looks free.
	intrinsics.atomic_store_explicit(&lk.locked, 0, .Release)
	pop_off()
}

// Does this hart hold the lock? Interrupts must be off.
holding :: proc "contextless" (lk: ^Spinlock) -> bool {
	return lk.locked != 0 && lk.cpu == mycpu()
}

// push_off / pop_off are intr_off / intr_on that nest: two push_offs take
// two pop_offs to undo, and if interrupts were off to start with, they
// stay off.
push_off :: proc "contextless" () {
	// Interrupts off, learning whether they were on: one instruction, so
	// nothing can come in between.
	old := rc_sstatus(SSTATUS_SIE) & SSTATUS_SIE != 0
	c := mycpu()
	if c.noff == 0 {
		c.intena = old
	}
	c.noff += 1
}

pop_off :: proc() {
	c := mycpu()
	if intr_get() {
		panic("pop_off - interruptible")
	}
	if c.noff < 1 {
		panic("pop_off")
	}
	c.noff -= 1
	if c.noff == 0 && c.intena {
		intr_on()
	}
}
