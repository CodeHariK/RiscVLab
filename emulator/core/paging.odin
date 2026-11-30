package rv

// Virtual memory (Sv39, docs: paging): satp says which page table turns
// supervisor and user mode's virtual addresses into physical ones.
//
// With satp in Sv39 mode, every fetch, load and store in supervisor and
// user mode is translated: cpu_step for fetches, data_address for loads,
// stores and atomics. The TLB (tlb.odin) answers most of them; the rest
// go through the page walk (translate), and a step's own accesses then
// set the A and D bits in the entries they used (pte_mark). Machine mode,
// and Bare mode, use addresses as they are.

// SFENCE.VMA rs1, rs2: "the page tables changed, forget what you
// remembered of them". R-type: funct7 0001001, funct3 000, rd 0, opcode
// SYSTEM; rs1 can name one virtual address and rs2 one address space
// (ASID), zero meaning all of them.
//
//   bits:  31..25    24..20  19..15  14..12  11..7   6..0
//          0001001   rs2     rs1     000     00000   1110011
SFENCE_VMA_MASK :: u32(0xFE00_7FFF) // all but rs1 and rs2
SFENCE_VMA_MATCH :: u32(0x1200_0073)

is_sfence_vma :: #force_inline proc(instruction: u32) -> bool {
	return instruction & SFENCE_VMA_MASK == SFENCE_VMA_MATCH
}

// The hart keeps recent translations in its TLB (tlb.odin), so it
// doesn't walk the page table on every access; after changing a page
// table the kernel must flush it with SFENCE.VMA. This one forgets them
// all, whatever rs1 and rs2 name (allowed: forgetting more is never
// wrong). User mode may not execute it, and supervisor mode may not while
// mstatus.TVM is set (machine mode, e.g. a hypervisor, wants to handle
// page-table changes itself).
exec_sfence_vma :: proc(cpu: ^Cpu, instruction: u32) -> Step_Result {
	when DEBUG_RECORD_STEPS {
		step_path_push(cpu, .Exec_Sfence_Vma)
	}

	if cpu.privilege == .User || (cpu.privilege == .Supervisor && cpu.csr.mstatus & MSTATUS_TVM != 0) {
		return illegal_instruction(instruction)
	}
	tlb_flush(cpu)
	return nil
}

// True when this hart's fetches go through the page table right now:
// below machine mode, with satp in Sv39 mode. Checked on every fetch, so
// it is two compares.
fetch_paging_on :: #force_inline proc(cpu: ^Cpu) -> bool {
	return cpu.csr.satp & SATP_MODE == SATP_MODE_SV39 && cpu.privilege != .Machine
}

// The same for loads and stores (and atomics), which machine mode can
// also send through the page table, with mstatus.MPRV. In Bare mode the
// first compare already says no, so MPRV costs nothing there.
data_paging_on :: #force_inline proc(cpu: ^Cpu) -> bool {
	return cpu.csr.satp & SATP_MODE == SATP_MODE_SV39 && (cpu.privilege != .Machine || cpu.csr.mstatus & MSTATUS_MPRV != 0)
}

// The privilege level an access is translated and checked with: the
// hart's own, except for machine mode's loads and stores with
// mstatus.MPRV set: those use MPP's level, as if the hart were there
// (firmware reading a buffer at a kernel's or a process's address).
// Fetches always use the hart's own level. With MPP = machine, MPRV
// changes nothing.
access_privilege :: #force_inline proc(cpu: ^Cpu, access: Access_Kind) -> Privilege {
	if access != .Fetch && cpu.privilege == .Machine && cpu.csr.mstatus & MSTATUS_MPRV != 0 {
		return mstatus_mpp(cpu.csr.mstatus)
	}
	return cpu.privilege
}

// The physical address a load or store (or atomic) of `size` bytes at
// `virtual` uses: `virtual` itself without paging; otherwise the page
// walk's answer, or the trap (mtval / stval = the virtual address).
data_address :: #force_inline proc(cpu: ^Cpu, bus: ^Bus, virtual: u64, size: u64, access: Access_Kind) -> (physical: u64, trap: Step_Result) {
	if !data_paging_on(cpu) {
		return virtual, nil
	}
	return data_address_paged(cpu, bus, virtual, size, access)
}

// Where the instruction at pc really is, with paging on (cpu_step).
// Never inlined, and returning plain values, not a Step_Result: either
// one made cpu_step, which runs on every step, heavier even when paging is
// off (the benchmark was 13% slower; with this, about 3%: the check).
// `virtual` is the pc, or pc + 2 for the second half of a 4-byte
// instruction that starts 2 bytes before a page ends (fetch_finish).
fetch_address_paged :: #force_no_inline proc(cpu: ^Cpu, bus: ^Bus, virtual: u64) -> (physical: u64, fault: Trap_Cause, ok: bool) {
	if hit_physical, hit := tlb_lookup(cpu, virtual, .Fetch, cpu.privilege); hit {
		return hit_physical, {}, true
	}
	translation: Translation
	translation, fault, ok = translate(cpu, bus, virtual, .Fetch)
	if ok {
		pte_mark(cpu, bus, translation, .Fetch)
		tlb_insert(cpu, virtual, .Fetch, cpu.privilege, translation.physical)
	}
	return translation.physical, fault, ok
}

// With paging on. An access that runs into the next page would need a
// second translation (and could fault halfway); the spec lets a hart call
// it misaligned instead, which this one does. xv6 never does it.
@(private = "file")
data_address_paged :: #force_no_inline proc(cpu: ^Cpu, bus: ^Bus, virtual: u64, size: u64, access: Access_Kind) -> (physical: u64, trap: Step_Result) {
	privilege := access_privilege(cpu, access)
	if privilege == .Machine {
		return virtual, nil // MPRV with MPP = machine: no translation after all
	}
	if virtual & 0xFFF + size > 4096 {
		return 0, trap_make(.Load_Address_Misaligned if access == .Load else .Store_Address_Misaligned, virtual)
	}
	if hit_physical, hit := tlb_lookup(cpu, virtual, access, privilege); hit {
		return hit_physical, nil
	}
	translation, fault, ok := translate(cpu, bus, virtual, access)
	if !ok {
		return 0, trap_make(fault, virtual)
	}
	pte_mark(cpu, bus, translation, access)
	tlb_insert(cpu, virtual, access, privilege, translation.physical)
	return translation.physical, nil
}

// Sets A ("accessed"), and D ("dirty") for a store, in the leaf entry
// the walk used, if they aren't set yet: the OS reads them to see which
// pages were used (to pick ones to evict) and which were written (to
// write back to disk). The spec lets a hart either set them itself or
// page-fault so software sets them; xv6 needs the first (its mappages
// writes entries without A or D, and nothing sets them later).
//
// Only the step's real accesses call it, after a walk that didn't fault:
// the debugger's peeks use translate alone and change nothing. A step
// marks at most three entries: the fetch's (two when a 4-byte instruction
// crosses into the next page) and the data access's (the same one when
// code and data share a page); undo puts them back
// (machine_step_back). Usually the bits are already set, and nothing is
// written.
//
// Never inlined: inlined into the two helpers above it made the Bare-mode
// benchmark 3% slower, though it never runs there (the bigger helpers
// moved the hot code around).
@(private = "file")
pte_mark :: #force_no_inline proc(cpu: ^Cpu, bus: ^Bus, translation: Translation, access: Access_Kind) {
	wanted := (PTE_A | PTE_D) if access == .Store else PTE_A
	if translation.pte & wanted == wanted {
		return
	}
	bytes, _ := bus_ram_slice(bus, translation.pte_address, 8) // in RAM: the walk just read it
	when DEBUG_RECORD_STEPS {
		undo := &cpu.debug_undo
		undo.pte_address[undo.pte_changes] = translation.pte_address
		undo.pte_old[undo.pte_changes] = translation.pte
		undo.pte_changes += 1
	}
	(^u64)(raw_data(bytes))^ = translation.pte | wanted
}

// ------------------------------------------------------------ the page walk
//
// Sv39 splits a virtual address into three 9-bit virtual page numbers and
// a 12-bit offset; each VPN picks one of 512 entries in one level of the
// page table:
//
//   bits:  63..39     | 38..30 | 29..21 | 20..12 | 11..0
//          copies of  | VPN[2] | VPN[1] | VPN[0] | offset
//          bit 38
//
//   satp.PPN -> level-2 table -> level-1 table -> level-0 table -> page
//
// A page-table entry (PTE), 8 bytes:
//
//   bits:  63..54 | 53..10 | 9..8 | 7 | 6 | 5 | 4 | 3 | 2 | 1 | 0
//          (0)    |  PPN   | RSW  | D | A | G | U | X | W | R | V
//
//   V  valid           R W X  read / write / run (all 0: points to the
//   U  user mode's            next table instead of a page)
//   A  accessed        D  written ("dirty")      G  global   RSW  for software
//
// The address an entry points to is PPN * 4096: (pte >> 10) << 12.
//
// Worked example (docs: paging, and paging_test.odin): virtual address
// 0x40203234 is VPN[2] = 1, VPN[1] = 1, VPN[0] = 3, offset 0x234. With
// the root table at 0x80010000, the walk reads the entries at
// 0x80010008, 0x80011008 and 0x80012018, and the last one points to the
// page at 0x80050000: physical address 0x80050234.

PTE_V :: u64(1) << 0
PTE_R :: u64(1) << 1
PTE_W :: u64(1) << 2
PTE_X :: u64(1) << 3
PTE_U :: u64(1) << 4
PTE_G :: u64(1) << 5
PTE_A :: u64(1) << 6
PTE_D :: u64(1) << 7
PTE_RESERVED :: ~((u64(1) << 54) - 1) // bits 63..54: for extensions this hart doesn't have
PPN_MASK :: (u64(1) << 44) - 1 // a physical page number: 44 bits

SATP_MODE_SV39 :: u64(8) << 60

// The page number in a PTE or satp, and the address it means.
pte_ppn :: #force_inline proc(pte: u64) -> u64 {
	return (pte >> 10) & PPN_MASK
}

// What an access is for: each needs its own permission (X, R, W), and
// faults with its own cause.
Access_Kind :: enum u8 {
	Fetch, // an instruction: needs X
	Load,  // needs R (or X, with mstatus.MXR)
	Store, // stores and atomics: needs W
}

// Where a virtual address ended up, and the leaf entry that said so (for
// the A / D bits, and the debugger). In Bare mode, or in machine mode,
// physical = virtual and there is no entry (pte_address = 0).
Translation :: struct {
	physical:    u64,
	pte_address: u64,
	pte:         u64,
	level:       int, // where the walk stopped: 0 a 4 KiB page, 1 a 2 MiB one, 2 a 1 GiB one
}

// Translates `virtual` for an access of kind `access` at the level it
// is checked with (access_privilege: the hart's own, or MPP's with
// MPRV). ok = false: the access faults, with `fault`: a page fault, or
// an access fault if a page-table entry isn't in RAM.
// Reads the page table, changes nothing: the step's own accesses then
// set A and D (pte_mark), the debugger's peeks don't.
translate :: proc(cpu: ^Cpu, bus: ^Bus, virtual: u64, access: Access_Kind) -> (translation: Translation, fault: Trap_Cause, ok: bool) {
	return walk(cpu, bus, virtual, access, false, nil)
}

// The same walk, also telling what it read at each level and why it
// stopped: for the debugger's Paging tab, so it shows the hart's own walk
// rather than a copy of it.
translate_traced :: proc(cpu: ^Cpu, bus: ^Bus, virtual: u64, access: Access_Kind) -> (translation: Translation, fault: Trap_Cause, ok: bool, trace: Walk_Trace) {
	translation, fault, ok = walk(cpu, bus, virtual, access, true, &trace)
	return
}

// One entry the walk read.
Walk_Level :: struct {
	level:       int, // 2, 1 or 0
	vpn:         u64, // the 9 address bits that picked the entry
	pte_address: u64,
	pte:         u64,
}

// What a walk did, for the debugger (translate_traced).
Walk_Trace :: struct {
	privilege:  Privilege, // the level it was checked at
	translated: bool, // false: Bare mode or machine mode, physical = virtual
	levels:     [3]Walk_Level, // the entries read, top level first
	count:      int,
	fault:      Walk_Fault, // why it stopped short; .None if it found the page
}

// Why a walk faults. The last entry read (Walk_Trace.levels) is the one
// that said no, except for Outside_39_Bits (nothing read).
Walk_Fault :: enum u8 {
	None,
	Outside_39_Bits, // bits 63..39 aren't copies of bit 38
	Table_Outside_Ram, // an access fault, not a page fault
	Not_Valid, // V = 0: nothing mapped
	Write_Without_Read, // W = 1, R = 0: reserved
	Reserved_Bits, // bits 63..54 set
	Pointer_At_Level_0, // no R W X at the last level: there is no next table
	Pointer_With_A_D_U, // A, D and U must be 0 on a pointer
	Not_User_Page, // user mode, and the page has no U
	User_Page_Without_Sum, // supervisor mode, a U page, mstatus.SUM = 0
	Supervisor_Fetch_User_Page, // supervisor mode never runs user pages
	Not_Executable, // a fetch, X = 0
	Not_Readable, // a load, R = 0 (and not X with MXR)
	Not_Writable, // a store, W = 0
	Superpage_Misaligned, // a 2 MiB or 1 GiB page not starting on its size
}

// The walk itself. TRACE is a compile-time switch: Odin builds two copies,
// and the one the hart uses (TRACE = false, trace = nil) has no tracing
// code in it at all.
@(private = "file")
walk :: proc(cpu: ^Cpu, bus: ^Bus, virtual: u64, access: Access_Kind, $TRACE: bool, trace: ^Walk_Trace) -> (translation: Translation, fault: Trap_Cause, ok: bool) {
	satp := cpu.csr.satp
	privilege := access_privilege(cpu, access)
	when TRACE {
		trace.privilege = privilege
	}
	if satp & SATP_MODE != SATP_MODE_SV39 || privilege == .Machine {
		return {physical = virtual}, {}, true // no translation
	}
	when TRACE {
		trace.translated = true
	}
	page_fault := page_fault_cause(access)

	// Bits 63..39 must all equal bit 38: shift bit 38 to the top, then
	// back with the sign copied, and nothing may change.
	if u64(i64(virtual << 25) >> 25) != virtual {
		when TRACE {
			trace.fault = .Outside_39_Bits
		}
		return {}, page_fault, false
	}

	table := (satp & PPN_MASK) << 12 // satp's PPN is bits 43..0: the root table
	for level := 2; level >= 0; level -= 1 {
		vpn := (virtual >> (12 + 9 * u64(level))) & 0x1FF
		pte_address := table + vpn * 8
		pte, in_ram := pte_read(bus, pte_address)
		when TRACE {
			trace.levels[trace.count] = {level, vpn, pte_address, pte}
			trace.count += 1
		}
		if !in_ram {
			when TRACE {
				trace.fault = .Table_Outside_Ram
			}
			return {}, access_fault_cause(access), false
		}
		problem := Walk_Fault.None
		if pte & PTE_V == 0 {
			problem = .Not_Valid
		} else if pte & (PTE_R | PTE_W) == PTE_W {
			problem = .Write_Without_Read
		} else if pte & PTE_RESERVED != 0 {
			problem = .Reserved_Bits
		} else if pte & (PTE_R | PTE_X) == 0 {
			// A pointer to the next level's table. The last level must be
			// a page; and on a pointer, D, A and U are reserved.
			if level == 0 {
				problem = .Pointer_At_Level_0
			} else if pte & (PTE_D | PTE_A | PTE_U) != 0 {
				problem = .Pointer_With_A_D_U
			} else {
				table = pte_ppn(pte) << 12
				continue
			}
		} else {
			// A page (a leaf). May this access, at this level, use it?
			problem = pte_permission(cpu, privilege, pte, access)
		}
		// A superpage (level 1 or 2) must start on its own size: the low
		// 9 * level bits of its page number must be 0.
		page_bits := 12 + 9 * u64(level) // 12, 21 or 30
		if problem == .None && pte_ppn(pte) & ((u64(1) << (page_bits - 12)) - 1) != 0 {
			problem = .Superpage_Misaligned
		}
		if problem != .None {
			when TRACE {
				trace.fault = problem
			}
			return {}, page_fault, false
		}
		offset_mask := (u64(1) << page_bits) - 1
		physical := (pte_ppn(pte) << 12) & ~offset_mask | virtual & offset_mask
		return {physical = physical, pte_address = pte_address, pte = pte, level = level}, {}, true
	}
	unreachable() // level 0 always returns
}

// A page's permissions against the access and the level it is checked at
// (access_privilege): .None if allowed, else why not.
//
//   user mode         the page must have U
//   supervisor mode   a U page only with mstatus.SUM, and never to run
//   fetch / load / store   X / R (or X with mstatus.MXR) / W
@(private = "file")
pte_permission :: proc(cpu: ^Cpu, privilege: Privilege, pte: u64, access: Access_Kind) -> Walk_Fault {
	status := cpu.csr.mstatus
	user_page := pte & PTE_U != 0
	switch privilege {
	case .User:
		if !user_page {
			return .Not_User_Page
		}
	case .Supervisor:
		if user_page && access == .Fetch {
			return .Supervisor_Fetch_User_Page
		}
		if user_page && status & MSTATUS_SUM == 0 {
			return .User_Page_Without_Sum
		}
	case .Machine:
	}
	switch access {
	case .Fetch:
		if pte & PTE_X == 0 {
			return .Not_Executable
		}
	case .Load:
		if pte & PTE_R == 0 && !(pte & PTE_X != 0 && status & MSTATUS_MXR != 0) {
			return .Not_Readable
		}
	case .Store:
		if pte & PTE_W == 0 {
			return .Not_Writable
		}
	}
	return .None
}

// A page-table entry: 8 bytes, which must be in RAM.
@(private = "file")
pte_read :: proc(bus: ^Bus, address: u64) -> (pte: u64, ok: bool) {
	bytes := bus_ram_slice(bus, address, 8) or_return
	return (^u64)(raw_data(bytes))^, true
}

page_fault_cause :: proc(access: Access_Kind) -> Trap_Cause {
	switch access {
	case .Fetch:
		return .Instruction_Page_Fault
	case .Load:
		return .Load_Page_Fault
	case .Store:
	}
	return .Store_Page_Fault
}

@(private = "file")
access_fault_cause :: proc(access: Access_Kind) -> Trap_Cause {
	switch access {
	case .Fetch:
		return .Instruction_Access_Fault
	case .Load:
		return .Load_Access_Fault
	case .Store:
	}
	return .Store_Access_Fault
}
