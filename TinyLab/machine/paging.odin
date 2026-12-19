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
//   points to the next table   U user   A accessed, D dirty (T5c)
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
// There is no TLB: the table is walked on every access (RISC-V allows
// that), so sfence.vma has nothing to do. (Not yet: A and D, and the
// trap frame at virtual addresses, T5c.)

PTE_V :: u32(1 << 0) // valid
PTE_R :: u32(1 << 1) // the page may be read
PTE_W :: u32(1 << 2) // written
PTE_X :: u32(1 << 3) // run as code
PTE_U :: u32(1 << 4) // a user page: user mode may use it, kernel mode only with SUM
PTE_A :: u32(1 << 6) // accessed (T5c)
PTE_D :: u32(1 << 7) // dirty: written (T5c)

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
}

// The physical address of virtual address `va`, for `access`, by
// walking the page table (paging must be on).
translate :: proc(va: u32, access: Access_Type) -> (pa: u32, result: Translation) {
	w := walk(va, access)
	switch w.ending {
	case .Mapped:
		return w.pa, .Ok
	case .No_Ram, .Too_High:
		return 0, .Access_Fault
	case .Not_Valid, .W_Without_R, .Pointer_At_Level_0, .Kernel_Page, .User_Page, .Not_Allowed, .Megapage_Misaligned:
	}
	return 0, .Page_Fault
}

// The walk itself, step by step (translate uses it; so does the
// debugger, to show it). Changes nothing.
walk :: proc(va: u32, access: Access_Type) -> (w: Walk) {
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
		if cpu.mode == .User {
			if pte & PTE_U == 0 {
				w.ending = .Kernel_Page
				return
			}
		} else if pte & PTE_U != 0 && (access == .Fetch || csrs.sstatus & SSTATUS_SUM == 0) {
			w.ending = .User_Page // the kernel never runs user code, and reads / writes it only with SUM
			return
		}
		needed := [Access_Type]u32{.Fetch = PTE_X, .Load = PTE_R, .Store = PTE_W}
		if pte & needed[access] == 0 {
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
		return
	}
	return
}

// The instruction at virtual address `va`. Instructions are 4-byte
// aligned, so one never crosses a page.
vm_fetch :: proc(va: u32) -> (inst: u32, stop: Stop) {
	pa := va
	if paging_on() {
		result: Translation
		if pa, result = translate(va, .Fetch); result != .Ok {
			return 0, .Fetch_Page_Fault if result == .Page_Fault else .Fetch_Fault
		}
	}
	value, ok := ram_read(pa, 4) // code runs from RAM only
	if !ok {
		return 0, .Fetch_Fault
	}
	return value, .None
}

// A load of `size` bytes at virtual address `va` (fault_address set if
// it fails). One that crosses into the next page (loads may be
// misaligned) is translated a byte at a time: the two pages can be
// anywhere in physical memory.
vm_load :: proc(va: u32, size: u32) -> (value: u32, stop: Stop) {
	if !paging_on() || va % PAGE_SIZE + size <= PAGE_SIZE {
		pa := va
		if paging_on() {
			result: Translation
			if pa, result = translate(va, .Load); result != .Ok {
				fault_address = va
				return 0, .Load_Page_Fault if result == .Page_Fault else .Load_Fault
			}
		}
		ok: bool
		if value, ok = bus_load(pa, size); !ok {
			fault_address = va
			return 0, .Load_Fault
		}
		return value, .None
	}
	for i in 0 ..< size {
		byte_value, byte_stop := vm_load(va + i, 1)
		if byte_stop != .None {
			return 0, byte_stop
		}
		value |= byte_value << (8 * i)
	}
	return value, .None
}

// A store of the low `size` bytes of `value` at virtual address `va`.
// One that crosses into the next page is translated a byte at a time,
// all of them before any byte is written: a fault changes nothing.
vm_store :: proc(va: u32, size: u32, value: u32) -> Stop {
	if !paging_on() {
		if !bus_store(va, size, value) {
			fault_address = va
			return .Store_Fault
		}
		return .None
	}
	physical: [4]u32
	pieces := u32(1) if va % PAGE_SIZE + size <= PAGE_SIZE else size
	for i in 0 ..< pieces {
		result: Translation
		if physical[i], result = translate(va + i, .Store); result != .Ok {
			fault_address = va + i
			return .Store_Page_Fault if result == .Page_Fault else .Store_Fault
		}
	}
	if pieces == 1 {
		if !bus_store(physical[0], size, value) {
			fault_address = va
			return .Store_Fault
		}
		return .None
	}
	for i in 0 ..< size {
		if !bus_store(physical[i], 1, value >> (8 * i)) {
			fault_address = va + i
			return .Store_Fault
		}
	}
	return .None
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
