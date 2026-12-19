package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Paging tab (side panel): satp, then the page walk the next step
// will do (machine/paging.odin's walk, which changes nothing): for the
// fetch at pc, and for the load or store the instruction makes (twice
// for one that crosses into the next page). Each
// level: the table, the entry VPN picks in it, the entry and its flags;
// then the physical address, or why it is a page fault.
//
//   satp 80080003: paging on (Sv32), the top table at 80003000
//   the next load: 40000ffe
//     VPN[1] 100   VPN[0] 000   offset ffe
//     level 1  table 80003000 [100] -> 80003400 = 20001001  V
//              points to the next table, at 80004000
//     level 0  table 80004000 [000] -> 80004000 = 200014c3  V R
//              a 4 KB page at 80005000
//     -> physical 80005ffe
//
// Below the walks, everything the page table maps (page_mappings.odin).

paging_tab :: proc(session: ^Session) {
	colors := ui.palette()
	satp := m.csrs.satp
	text := fmt.tprintf("satp %08x: paging off, every address is physical", satp)
	if m.paging_on() {
		text = fmt.tprintf("satp %08x: paging on (Sv32), the top table at %08x", satp, (satp & m.SATP_PPN) << 12)
	}
	wrapped_text(panel_ids[.Side], text, ui.text_config(.Code_Small, colors.accent))
	if !m.paging_on() {
		return
	}
	rows := make([dynamic]ui.Table_Row, 0, 16, context.temp_allocator)
	walk_rows(&rows, "the next fetch", m.cpu.pc, .Fetch)
	next := next_access()
	if next.kind != .None {
		access: m.Access_Type = .Load if next.kind == .Load else .Store
		what := "the next load" if next.kind == .Load else "the next store"
		walk_rows(&rows, what, next.address, access)
		// Across into the next page (it may be misaligned): the CPU walks
		// again for the bytes there.
		last := next.address + next.size - 1
		if last / m.PAGE_SIZE != next.address / m.PAGE_SIZE {
			walk_rows(&rows, fmt.tprintf("%s, its bytes in the next page", what), last &~ (m.PAGE_SIZE - 1), access)
		}
	}
	options := ui.TABLE_LIST
	if box, found := panel_box(.Side); found {
		options.width = box.width - 2 * ui.PANEL_PADDING
	}
	ui.table(clay.ID("PagingTable"), rows[:], options)
	mappings_table(session, options)
}

// One walk, as rows: a heading, the address's parts, a row per level,
// the result.
@(private = "file")
walk_rows :: proc(rows: ^[dynamic]ui.Table_Row, what: string, va: u32, access: m.Access_Type) {
	colors := ui.palette()
	walk := m.walk(va, access)
	append(rows, ui.Table_Row{cells = ui.cells({text = fmt.tprintf("%s: %08x", what, va)}), color = colors.title, span = true})
	parts := fmt.tprintf("  VPN[1] %03x   VPN[0] %03x   offset %03x", va >> 22, (va >> 12) & 0x3ff, va & 0xfff)
	if walk.count == 1 && walk.levels[0].pte & (m.PTE_R | m.PTE_X) != 0 {
		// A megapage: VPN[0] picks no table, the low 22 bits are all offset.
		parts = fmt.tprintf("  VPN[1] %03x   offset in the 4 MB page %06x", va >> 22, va & 0x3f_ffff)
	}
	append(rows, ui.Table_Row{cells = ui.cells({text = parts}), color = colors.text_dim, span = true})
	for i in 0 ..< walk.count {
		step := walk.levels[i]
		level := 1 - i
		entry := step.table + u64(step.index) * 4
		read := i < walk.count - 1 || (walk.ending != .No_Ram && walk.ending != .Too_High)
		pte_text := fmt.tprintf("%08x", step.pte) if read else "--------"
		append(rows, ui.Table_Row{cells = ui.cells(
			{text = fmt.tprintf("  level %d", level)},
			{text = fmt.tprintf("table %08x [%03x] -> %08x", step.table, step.index, entry), color = colors.text_dim},
			{text = pte_text},
			{text = flag_names(step.pte) if read else "", color = field_color(.Funct)},
		)})
		meaning := level_meaning(walk, i, level)
		append(rows, ui.Table_Row{cells = ui.cells({text = meaning}), color = colors.text_dim, span = true, span_from = 1})
	}
	result := fmt.tprintf("  -> physical %08x", walk.pa) if walk.ending == .Mapped else fmt.tprintf("  -> %s", walk_failure(walk.ending, access))
	append(rows, ui.Table_Row{
		cells = ui.cells({text = result}),
		color = colors.accent if walk.ending == .Mapped else colors.stopped,
		span = true,
	})
}

// What one level's entry did: pointed on, mapped the page, or stopped.
@(private = "file")
level_meaning :: proc(walk: m.Walk, i: int, level: int) -> string {
	pte := walk.levels[i].pte
	if i < walk.count - 1 {
		return fmt.tprintf("points to the next table, at %08x", (pte >> 10) << 12)
	}
	if walk.ending == .Mapped {
		if level == 1 {
			return fmt.tprintf("a 4 MB megapage at %08x", (pte >> 10) << 12)
		}
		return fmt.tprintf("a 4 KB page at %08x", (pte >> 10) << 12)
	}
	return ""
}

// Why a walk failed, and the fault it is.
@(private = "file")
walk_failure :: proc(ending: m.Walk_End, access: m.Access_Type) -> string {
	page_fault := [m.Access_Type]string{.Fetch = "instruction page fault (12)", .Load = "load page fault (13)", .Store = "store page fault (15)"}
	access_fault := [m.Access_Type]string{.Fetch = "instruction access fault (1)", .Load = "load access fault (5)", .Store = "store access fault (7)"}
	needed := [m.Access_Type]string{.Fetch = "X", .Load = "R", .Store = "W"}
	switch ending {
	case .Mapped:
		return ""
	case .Not_Valid:
		return fmt.tprintf("%s: the entry isn't valid (no V)", page_fault[access])
	case .W_Without_R:
		return fmt.tprintf("%s: W without R is reserved", page_fault[access])
	case .Pointer_At_Level_0:
		return fmt.tprintf("%s: a second-level entry must map a page (R, W or X)", page_fault[access])
	case .Kernel_Page:
		return fmt.tprintf("%s: user mode, and the page has no U (a kernel page)", page_fault[access])
	case .User_Page:
		if access == .Fetch {
			return fmt.tprintf("%s: a user page (U): kernel mode never runs one", page_fault[access])
		}
		return fmt.tprintf("%s: a user page (U): kernel mode needs sstatus.SUM", page_fault[access])
	case .Not_Allowed:
		return fmt.tprintf("%s: the page has no %s", page_fault[access], needed[access])
	case .Megapage_Misaligned:
		return fmt.tprintf("%s: a megapage must be 4 MB aligned (PPN[0] 0)", page_fault[access])
	case .No_Ram:
		return fmt.tprintf("%s: the entry would be read from where there is no RAM", access_fault[access])
	case .Too_High:
		return fmt.tprintf("%s: past 4 GB, more than this machine has", access_fault[access])
	}
	return ""
}
