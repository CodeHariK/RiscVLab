package view

import "core:fmt"
import rv "../../core"
import ui "../ui"
import state "../state"

// The Paging tab: the page walk for the next fetch, and for the next load
// or store if the instruction makes one, level by level, as the hart will
// do it (rv.translate_traced: the hart's own walk, which only reads):
//
//   satp: Sv39, root table at 0x80010000; the hart is in supervisor mode
//
//   next load, 8 bytes at 0x40203234 (checked as supervisor)
//   VPN[2] 1 | VPN[1] 1 | VPN[0] 3 | offset 0x234
//   level 2 [1]  0x80010008 = 0x0000000020004401  V - - - - - - -  -> table at 0x80011000
//   level 1 [1]  0x80011008 = 0x0000000020004801  V - - - - - - -  -> table at 0x80012000
//   level 0 [3]  0x80012018 = 0x0000000020014007  V R W - - - - -  -> 4 KiB page at 0x80050000
//   physical 0x80050234; this step sets A in the entry at 0x80012018
//
// A walk that would fault stops at the entry that said no, and says why.
// In Bare mode there is no walk to show.

@(private)
tab_paging :: proc(session: ^state.Session) {
	colors := ui.palette()
	cpu := &session.machine.cpu
	satp := cpu.csr.satp
	if satp & rv.SATP_MODE != rv.SATP_MODE_SV39 {
		wrapped_text(
			"satp: Bare (mode 0): addresses are used as they are, with no page table. A program turns paging on by writing satp with mode 8 (Sv39). Docs: paging.",
			ui.text_config(.Code_Small, colors.text_dim),
		)
		return
	}
	wrapped_text(
		fmt.tprintf("satp: Sv39, root table at 0x%x; the hart is in %v mode", (satp & rv.PPN_MASK) << 12, cpu.privilege),
		ui.text_config(.Code_Small, colors.accent),
	)

	walk_section(session, "next fetch", cpu.pc, .Fetch)
	access := state.next_memory_access(session)
	if access.kind != .None {
		// Without a walk (or when it fails) the access keeps the
		// instruction's own address in `address`.
		virtual := access.virtual if access.virtual != 0 else access.address
		kind := rv.Access_Kind.Load if access.kind == .Load else .Store
		label := fmt.tprintf("next %s, %d bytes", "load" if kind == .Load else "store", access.size)
		walk_section(session, label, virtual, kind)
	}
}

// One access's walk: what it is, the address split into VPNs, one line per
// entry read, and the result or why it faults.
@(private = "file")
walk_section :: proc(session: ^state.Session, label: string, virtual: u64, access: rv.Access_Kind) {
	colors := ui.palette()
	small := ui.text_config(.Code_Small, colors.text)
	dim := ui.text_config(.Code_Small, colors.text_dim)
	translation, _, ok, trace := rv.translate_traced(&session.machine.cpu, &session.machine.bus, virtual, access)

	wrapped_text(" ", dim)
	wrapped_text(fmt.tprintf("%s at 0x%x (checked as %v)", label, virtual, trace.privilege), ui.text_config(.Code_Small, colors.title))
	if !trace.translated {
		wrapped_text("not translated: machine mode uses physical addresses (unless mstatus.MPRV)", dim)
		return
	}
	if trace.fault != .Outside_39_Bits {
		wrapped_text(
			fmt.tprintf(
				"VPN[2] %d | VPN[1] %d | VPN[0] %d | offset 0x%03x",
				(virtual >> 30) & 0x1FF,
				(virtual >> 21) & 0x1FF,
				(virtual >> 12) & 0x1FF,
				virtual & 0xFFF,
			),
			dim,
		)
	}
	for index in 0 ..< trace.count {
		entry := trace.levels[index]
		meaning := ""
		last := index == trace.count - 1
		switch {
		case last && trace.fault != .None:
			meaning = "" // the reason follows on its own line
		case entry.pte & (rv.PTE_R | rv.PTE_X) == 0:
			meaning = fmt.tprintf("-> table at 0x%x", rv.pte_ppn(entry.pte) << 12)
		case:
			meaning = fmt.tprintf("-> %s page at 0x%x", PAGE_SIZE_NAMES[entry.level], rv.pte_ppn(entry.pte) << 12)
		}
		wrapped_text(
			fmt.tprintf(
				"level %d [%d]  0x%x = 0x%016x  %s  %s",
				entry.level,
				entry.vpn,
				entry.pte_address,
				entry.pte,
				pte_flags_text(entry.pte),
				meaning,
			),
			small,
		)
	}
	if !ok {
		kind := "access fault" if trace.fault == .Table_Outside_Ram else "page fault"
		wrapped_text(fmt.tprintf("%s: %s", kind, WALK_FAULT_TEXT[trace.fault]), ui.text_config(.Code_Small, colors.stopped))
		return
	}
	// The A / D bits this step's access will set (rv pte_mark).
	wanted := (rv.PTE_A | rv.PTE_D) if access == .Store else rv.PTE_A
	missing := wanted & ~translation.pte
	marks := ""
	switch missing {
	case rv.PTE_A:
		marks = fmt.tprintf("; this step sets A in the entry at 0x%x", translation.pte_address)
	case rv.PTE_D:
		marks = fmt.tprintf("; this step sets D in the entry at 0x%x", translation.pte_address)
	case rv.PTE_A | rv.PTE_D:
		marks = fmt.tprintf("; this step sets A and D in the entry at 0x%x", translation.pte_address)
	}
	wrapped_text(fmt.tprintf("physical 0x%x%s", translation.physical, marks), ui.text_config(.Code_Small, colors.accent))
}

// Where the walk stopped: the page's size by level.
@(private = "file")
PAGE_SIZE_NAMES := [3]string{"4 KiB", "2 MiB", "1 GiB"}

// "V R W - - - A -": each flag's letter if set, "-" if not (bits 0..7).
@(private = "file")
pte_flags_text :: proc(pte: u64) -> string {
	letters := "VRWXUGAD"
	buffer: [15]u8
	for i in 0 ..< 8 {
		buffer[i * 2] = letters[i] if pte & (u64(1) << uint(i)) != 0 else '-'
		if i < 7 {
			buffer[i * 2 + 1] = ' '
		}
	}
	return fmt.tprintf("%s", string(buffer[:]))
}

// Why a walk faults, in words (rv.Walk_Fault). Also the step details'.
@(private)
WALK_FAULT_TEXT := [rv.Walk_Fault]string {
	.None                       = "",
	.Outside_39_Bits            = "bits 63..39 aren't all copies of bit 38: outside the 39-bit address space",
	.Table_Outside_Ram          = "this entry's address isn't in RAM",
	.Not_Valid                  = "V = 0: nothing is mapped here",
	.Write_Without_Read         = "W without R: a reserved combination",
	.Reserved_Bits              = "bits 63..54 are set: reserved",
	.Pointer_At_Level_0         = "no R, W or X at level 0: a pointer, but there is no level below",
	.Pointer_With_A_D_U         = "a pointer with A, D or U set: they must be 0 on a pointer",
	.Not_User_Page              = "user mode, and the page has no U: it is the kernel's",
	.User_Page_Without_Sum      = "supervisor mode, a user page (U), and mstatus.SUM = 0",
	.Supervisor_Fetch_User_Page = "supervisor mode never runs code from a user page (U)",
	.Not_Executable             = "a fetch, and the page has no X",
	.Not_Readable               = "a load, and the page has no R (nor X with mstatus.MXR)",
	.Not_Writable               = "a store, and the page has no W",
	.Superpage_Misaligned       = "a superpage whose page number isn't a multiple of its size",
}
