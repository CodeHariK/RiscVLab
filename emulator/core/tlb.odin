package rv

// The TLB (translation lookaside buffer): the translations this hart
// used recently, so it doesn't walk the page table (three reads of RAM)
// on every fetch, load and store (docs: paging). Real harts have one for
// the same reason; with xv6 running, the walks took half the time.
//
// Three small tables, one per kind of access (fetch, load, store), each
// of TLB_SIZE entries. An entry says: virtual page V, checked at
// privilege P, is physical page F. Which entry a page may use is picked
// by the low bits of its page number (direct-mapped: a newer page with
// the same low bits takes the entry over).
//
// An entry is only made after a walk allowed that access and set the
// bits it needs (A; and D for a store: pte_mark). So a hit needs no
// permission check and no A / D update: the load table's entries are
// readable pages, the store table's writable and dirty ones. A store to
// a page that is only in the load table misses, walks, and sets D.
//
// The privilege an access is checked at (access_privilege) is part of an
// entry's tag, so user and supervisor mode, and machine mode with MPRV,
// never use each other's entries. mstatus.SUM and MXR change what a walk
// allows, so a write that changes them empties the TLB, as do sfence.vma
// and satp writes. Software that changes a page table and doesn't flush
// may get the old translation, which the spec allows: xv6 always
// flushes.
//
// The debugger's peeks (translate, translate_traced) don't use it: they
// show what the page table says now. Stepping back empties it, so a step
// done again walks again, as it did the first time (and undo can put
// back the A / D bits a walk set).

TLB_SIZE :: 64 // entries per kind of access; a power of 2

// tag: the virtual page number (bits 51..0), and the privilege + 1 above
// it (bits 57..56), so a zero entry (an empty one) matches nothing.
// page: the physical address of the page's first byte.
Tlb_Entry :: struct {
	tag:  u64,
	page: u64,
}

Tlb :: struct {
	entries: [Access_Kind][TLB_SIZE]Tlb_Entry,
}

@(private = "file")
tlb_tag :: #force_inline proc(virtual: u64, privilege: Privilege) -> u64 {
	return virtual >> 12 | (u64(privilege) + 1) << 56
}

// The physical address for `virtual`, if the TLB has its page for this
// kind of access at this privilege.
tlb_lookup :: #force_inline proc(cpu: ^Cpu, virtual: u64, access: Access_Kind, privilege: Privilege) -> (physical: u64, hit: bool) {
	entry := &cpu.tlb.entries[access][(virtual >> 12) & (TLB_SIZE - 1)]
	if entry.tag != tlb_tag(virtual, privilege) {
		return 0, false
	}
	return entry.page | virtual & 0xFFF, true
}

// Remembers a translation a walk just allowed (and pte_mark marked).
// A 2 MiB or 1 GiB page is kept 4 KiB at a time, like any other.
tlb_insert :: #force_inline proc(cpu: ^Cpu, virtual: u64, access: Access_Kind, privilege: Privilege, physical: u64) {
	cpu.tlb.entries[access][(virtual >> 12) & (TLB_SIZE - 1)] = {
		tag  = tlb_tag(virtual, privilege),
		page = physical &~ 0xFFF,
	}
}

// Forgets every translation.
tlb_flush :: proc(cpu: ^Cpu) {
	cpu.tlb = {}
}
