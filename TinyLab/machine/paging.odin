package machine

// Paging: RISC-V's Sv32 (docs/machine.md: Paging). With satp's MODE on,
// every fetch, load and store goes through a two-level page table that
// turns its virtual address into a physical one:
//
//    31          22 21          12 11            0
//   |    VPN[1]    |    VPN[0]    |    offset     |
//
// VPN[1] picks one of the 1024 entries of the top-level table (a 4 KB
// page at satp's physical page number). That entry either maps a whole
// 4 MB megapage itself, or points to a second-level table, where VPN[0]
// picks the entry that maps one 4 KB page. The offset is kept.
//
// An entry (a PTE) is 32 bits: the physical page number (bits 31..10:
// the page's address / 4096) and its flags:
//
//   V valid   R read   W write   X execute: an entry with none of R W X
//   points to the next table   U user   A accessed   D dirty
//
// U splits the pages between the modes. User mode may use only U pages:
// a user program can't touch the kernel. Kernel mode never runs a U page,
// and reads or writes one only while sstatus.SUM is set: the kernel turns
// it on just to copy a system call's data in or out, so a stray pointer
// into user memory faults instead.
//
// A translation that can't be done is a page fault (scause 12 fetch,
// 13 load, 15 store, stval the virtual address): an entry on the way
// isn't valid, has W without R, the page is the other mode's (U above),
// doesn't allow the access, or a megapage isn't 4 MB aligned. Reading an entry from where there is no
// RAM is an access fault instead (1, 5, 7), as on RISC-V.
//
// After an access that worked, the CPU sets A in the page's entry (the
// page was used), and D too for a store (it was written): a kernel reads
// them to pick pages to evict, and to know which must go back to disk
// first. Only the leaf changes, and only once the whole access has
// worked: an access that faults changes nothing.
//
// There is no TLB: the table is walked on every access (RISC-V allows
// that), so sfence.vma has nothing to do.

PTE_V :: u32(1 << 0) // valid
PTE_R :: u32(1 << 1) // the page may be read
PTE_W :: u32(1 << 2) // written
PTE_X :: u32(1 << 3) // run as code
PTE_U :: u32(1 << 4) // a user page: user mode may use it, kernel mode only with SUM
PTE_A :: u32(1 << 6) // accessed: the CPU sets it when the page is used
PTE_D :: u32(1 << 7) // dirty: the CPU sets it when the page is written

PAGE_SIZE :: u32(4096)

// What an access does with the page: the flag it needs.
Access_Type :: enum {
	Fetch, // X
	Load, // R
	Store, // W
}

Translation :: enum {
	Ok,
	Page_Fault, // the table doesn't allow it
	Access_Fault, // an entry would be read from where there is no RAM
}

paging_on :: proc() -> bool {
	return csrs.satp & SATP_MODE != 0
}

// Why a walk stopped, for the debugger's Paging tab (Walk).
Walk_End :: enum {
	Mapped, // a leaf allowed the access: physical address found
	Not_Valid, // an entry without V
	W_Without_R, // an entry with W but not R (reserved)
	Pointer_At_Level_0, // a second-level entry without R or X
	Kernel_Page, // user mode, and the page has no U
	User_Page, // kernel mode on a U page: a fetch, or a load / store without SUM
	Not_Allowed, // the page doesn't allow this access (R, W or X)
	Megapage_Misaligned, // a megapage whose PPN[0] isn't 0
	No_Ram, // an entry would be read from where there is no RAM
	Too_High, // past 4 GB (Sv32 can name 16 GB)
}

// One level of a walk: the table, the entry picked in it and its value.
Walk_Level :: struct {
	table: u64, // the table's physical address
	index: u32, // VPN[level]: which of its 1024 entries
	pte:   u32, // the entry (when it could be read)
}

// A whole walk, as the CPU did it: the levels it went through, from the
// top (levels[0] is level 1), and how it ended.
Walk :: struct {
	levels: [2]Walk_Level,
	count:  int,
	ending: Walk_End,
	pa:     u32, // when ending is .Mapped
	leaf:   u32, // the leaf entry's physical address, when .Mapped (for A and D)
}

// The physical address of virtual address `va`, for `access`, by
// walking the page table (paging must be on), and its leaf entry's
// address, for mark_used once the access has worked.
translate :: proc(va: u32, access: Access_Type) -> (pa: u32, result: Translation, leaf: u32) {
	w := walk(va, access)
	return w.pa, walk_result(w.ending), w.leaf
}

// What a walk's ending means for the access.
walk_result :: proc(ending: Walk_End) -> Translation {
	switch ending {
	case .Mapped:
		return .Ok
	case .No_Ram, .Too_High:
		return .Access_Fault
	case .Not_Valid, .W_Without_R, .Pointer_At_Level_0, .Kernel_Page, .User_Page, .Not_Allowed, .Megapage_Misaligned:
	}
	return .Page_Fault
}

// The walk itself, step by step (translate uses it; so does the
// debugger, to show it), with the CPU's mode and SUM. Changes nothing.
walk :: proc(va: u32, access: Access_Type) -> Walk {
	return walk_in_mode(va, access, cpu.mode)
}

// The walk as `mode` would do it (a trap pushes its frame as the kernel,
// whatever mode it came from). With `check` false the leaf's U and R / W
// / X aren't looked at: any mapped page will do (peek_address).
walk_in_mode :: proc(va: u32, access: Access_Type, mode: Mode, check := true) -> (w: Walk) {
	table := u64(csrs.satp & SATP_PPN) << 12 // the top-level table
	vpn := [2]u32{(va >> 12) & 0x3ff, va >> 22}
	for level := 1; level >= 0; level -= 1 {
		step := &w.levels[w.count]
		w.count += 1
		step.table = table
		step.index = vpn[level]
		entry_address := table + u64(vpn[level]) * 4
		if entry_address > 0xffff_ffff {
			w.ending = .Too_High
			return
		}
		pte, ok := ram_read(u32(entry_address), 4) // page tables are in RAM
		if !ok {
			w.ending = .No_Ram
			return
		}
		step.pte = pte
		switch {
		case pte & PTE_V == 0:
			w.ending = .Not_Valid
			return
		case pte & PTE_R == 0 && pte & PTE_W != 0:
			w.ending = .W_Without_R // reserved
			return
		}
		ppn := u64(pte >> 10)
		if pte & (PTE_R | PTE_X) == 0 {
			if level == 0 {
				w.ending = .Pointer_At_Level_0 // a pointer where only a page can be
				return
			}
			table = ppn << 12 // a pointer: on to the second level
			continue
		}
		// A leaf: this entry maps the page. First: is it this mode's?
		if !check {
			// (peek_address: any mapped page)
		} else if mode == .User {
			if pte & PTE_U == 0 {
				w.ending = .Kernel_Page
				return
			}
		} else if pte & PTE_U != 0 && (access == .Fetch || csrs.sstatus & SSTATUS_SUM == 0) {
			w.ending = .User_Page // the kernel never runs user code, and reads / writes it only with SUM
			return
		}
		needed := [Access_Type]u32{.Fetch = PTE_X, .Load = PTE_R, .Store = PTE_W}
		if check && pte & needed[access] == 0 {
			w.ending = .Not_Allowed
			return
		}
		physical: u64
		if level == 1 { // a 4 MB megapage: VPN[0] is part of the offset
			if ppn & 0x3ff != 0 {
				w.ending = .Megapage_Misaligned // its PPN[0] must be 0: 4 MB aligned
				return
			}
			physical = ppn << 12 | u64(va & 0x3f_ffff)
		} else {
			physical = ppn << 12 | u64(va & 0xfff)
		}
		if physical > 0xffff_ffff {
			w.ending = .Too_High // Sv32 can name 16 GB; this machine has 4
			return
		}
		w.ending = .Mapped
		w.pa = u32(physical)
		w.leaf = u32(entry_address)
		return
	}
	return
}

// Where virtual address `va` is in physical memory, if the page table
// maps it at all, whatever the page allows: for the debugger, which
// shows memory as the program sees it. Changes nothing (no A / D).
peek_address :: proc(va: u32) -> (pa: u32, ok: bool) {
	w := walk_in_mode(va, .Load, cpu.mode, check = false)
	return w.pa, w.ending == .Mapped
}

// Sets A in the leaf entry at `leaf`, and D for a store: the page was
// used (written). Called once an access has worked.
mark_used :: proc(leaf: u32, access: Access_Type) {
	pte, ok := ram_read(leaf, 4)
	if !ok {
		return
	}
	marked := pte | PTE_A
	if access == .Store {
		marked |= PTE_D
	}
	if marked != pte {
		ram_write(leaf, 4, marked)
	}
}

// The instruction at virtual address `va`. Instructions are 4-byte
// aligned, so one never crosses a page.
vm_fetch :: proc(va: u32) -> (inst: u32, stop: Stop) {
	pa, leaf := va, u32(0)
	if paging_on() {
		result: Translation
		if pa, result, leaf = translate(va, .Fetch); result != .Ok {
			return 0, .Fetch_Page_Fault if result == .Page_Fault else .Fetch_Fault
		}
		effect.paged = true
		effect.fetch_pa = pa
	}
	value, ok := ram_read(pa, 4) // code runs from RAM only
	if !ok {
		return 0, .Fetch_Fault
	}
	if paging_on() {
		mark_used(leaf, .Fetch)
	}
	return value, .None
}

// Where each byte of an access of `size` bytes at `va` is: one piece if
// it stays in its page; else (loads and stores may be misaligned) a
// piece per byte, as the two pages can be anywhere in physical memory.
// With paging off, the addresses as they are.
@(private = "file")
Pieces :: struct {
	count: u32,
	pa:    [4]u32,
	leaf:  [4]u32,
}

@(private = "file")
pieces_of :: proc(va: u32, size: u32, access: Access_Type) -> (pieces: Pieces, stop: Stop) {
	pieces.count = 1 if va % PAGE_SIZE + size <= PAGE_SIZE else size
	page_fault := [Access_Type]Stop{.Fetch = .Fetch_Page_Fault, .Load = .Load_Page_Fault, .Store = .Store_Page_Fault}
	access_fault := [Access_Type]Stop{.Fetch = .Fetch_Fault, .Load = .Load_Fault, .Store = .Store_Fault}
	for i in 0 ..< pieces.count {
		pieces.pa[i] = va + i
		if paging_on() {
			result: Translation
			if pieces.pa[i], result, pieces.leaf[i] = translate(va + i, access); result != .Ok {
				fault_address = va + i
				return pieces, page_fault[access] if result == .Page_Fault else access_fault[access]
			}
		}
	}
	return pieces, .None
}

// A load of `size` bytes at virtual address `va` (fault_address set if
// it fails). Every byte is translated before any is read.
vm_load :: proc(va: u32, size: u32) -> (value: u32, stop: Stop) {
	pieces := pieces_of(va, size, .Load) or_return
	if pieces.count == 1 {
		ok: bool
		if value, ok = bus_load(pieces.pa[0], size); !ok {
			fault_address = va
			return 0, .Load_Fault
		}
	} else {
		for i in 0 ..< size {
			byte_value, ok := bus_load(pieces.pa[i], 1)
			if !ok {
				fault_address = va + i
				return 0, .Load_Fault
			}
			value |= byte_value << (8 * i)
		}
	}
	if paging_on() {
		for i in 0 ..< pieces.count {
			mark_used(pieces.leaf[i], .Load)
		}
	}
	return value, .None
}

// A store of the low `size` bytes of `value` at virtual address `va`.
// Every byte is translated before any is written: a page fault changes
// nothing.
vm_store :: proc(va: u32, size: u32, value: u32) -> Stop {
	pieces := pieces_of(va, size, .Store) or_return
	if paging_on() {
		effect.store_pa = pieces.pa[0]
		effect.store_paged = true
	}
	if pieces.count == 1 {
		if !bus_store(pieces.pa[0], size, value) {
			fault_address = va
			return .Store_Fault
		}
	} else {
		for i in 0 ..< size {
			if !bus_store(pieces.pa[i], 1, value >> (8 * i)) {
				fault_address = va + i
				return .Store_Fault
			}
		}
	}
	if paging_on() {
		for i in 0 ..< pieces.count {
			mark_used(pieces.leaf[i], .Store)
		}
	}
	return .None
}

// Where a trap frame [frame, frame + FRAME_SIZE) is: at most two pieces
// (it may cross into the next page), each with its physical address. It
// is the kernel's, so with paging on each piece is translated as a
// kernel-mode load or store, whatever mode trapped. ok false if some of
// it can't be used (`bad` the first such address): unmapped, not
// allowed, or not in RAM.
Frame_Place :: struct {
	count: int,
	va:    [2]u32,
	size:  [2]u32,
	pa:    [2]u32,
	leaf:  [2]u32,
}

frame_place :: proc(frame: u32, access: Access_Type) -> (place: Frame_Place, bad: u32, result: Translation) {
	va, left := frame, u32(FRAME_SIZE)
	for left > 0 {
		i := place.count
		place.count += 1
		place.va[i] = va
		place.size[i] = min(left, PAGE_SIZE - va % PAGE_SIZE)
		place.pa[i] = va
		if paging_on() {
			w := walk_in_mode(va, access, .Kernel)
			if w.ending != .Mapped {
				return place, va, walk_result(w.ending)
			}
			place.pa[i], place.leaf[i] = w.pa, w.leaf
		}
		if !in_ram(place.pa[i], place.size[i]) {
			return place, va, .Access_Fault
		}
		va += place.size[i]
		left -= place.size[i]
	}
	return place, 0, .Ok
}

// The physical address of the frame's byte at virtual `va`.
frame_byte :: proc(place: Frame_Place, va: u32) -> u32 {
	i := 1 if place.count == 2 && va >= place.va[1] else 0
	return place.pa[i] + (va - place.va[i])
}

// A word of the frame (byte by byte: it may cross the page).
frame_write :: proc(place: Frame_Place, va: u32, value: u32) {
	for b in u32(0) ..< 4 {
		ram_write(frame_byte(place, va + b), 1, value >> (8 * b))
	}
}

frame_read :: proc(place: Frame_Place, va: u32) -> (value: u32) {
	for b in u32(0) ..< 4 {
		byte_value, _ := ram_read(frame_byte(place, va + b), 1)
		value |= byte_value << (8 * b)
	}
	return
}

// A / D for a frame written or read (paging on).
frame_used :: proc(place: Frame_Place, access: Access_Type) {
	if paging_on() {
		for i in 0 ..< place.count {
			mark_used(place.leaf[i], access)
		}
	}
}

SFENCE_VMA_FUNCT7 :: 0b0001001

// sfence.vma: "the page tables changed: forget translations kept from
// them". Kernel mode only (in user mode: illegal). There is no TLB here,
// every access walks the table, so there is nothing to forget; a kernel
// still needs it, for RISC-V machines that keep translations.
exec_sfence_vma :: proc() -> Stop {
	path_push(.Exec_Sfence_Vma)
	if cpu.mode != .Kernel {
		return .Illegal
	}
	return .None
}
