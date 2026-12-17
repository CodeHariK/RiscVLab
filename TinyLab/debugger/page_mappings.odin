package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Paging tab's second half: everything the page table maps, read
// from the tables in RAM (changing nothing), as QEMU's `info mem` lists
// it. Only valid entries; neighbouring pages that continue each other
// (the next virtual page to the next physical one, the same flags) are
// one line, RAM's eight megapages say:
//
//   mappings (the top table at 80100000):
//     40000000-40000fff -> 80103000  4 KB  V R      root[100] -> 80101000[000]
//     40001000-40001fff -> 80102000  4 KB  V R      root[100] -> 80101000[001]
//     80000000-81ffffff -> 80000000  32 MB  V R W X  root[200-207]
//
// An entry the CPU would refuse (W without R, a pointer in a
// second-level table, a misaligned megapage) is listed with why.

Mapping :: struct {
	va, pa:   u32,
	size:     u32, // bytes, all its pages together
	page:     u32, // its pages' size: 4 KB or 4 MB
	pte:      u32, // the leaf entry's flags (its low 10 bits)
	problem:  string, // why the CPU would refuse it; "" if fine
	first_j:  u32, // for merging 4 KB pages: their second-level indexes
	last_j:   u32,
	table:    u32,
	root_i:   u32,
	last_i:   u32, // for merging megapages: their top-level indexes
}

MAPPINGS_SHOWN :: 24 // lines at most; then "... and N more"

mappings_table :: proc(session: ^Session, options: ui.Table_Options) {
	colors := ui.palette()
	root := (m.csrs.satp & m.SATP_PPN) << 12
	mappings := page_mappings(root)
	rows := make([dynamic]ui.Table_Row, 0, MAPPINGS_SHOWN + 2, context.temp_allocator)
	append(&rows, ui.Table_Row{cells = ui.cells({text = fmt.tprintf("mappings (the top table at %08x):", root)}), color = colors.title, span = true})
	if len(mappings) == 0 {
		append(&rows, ui.Table_Row{cells = ui.cells({text = "  none: no valid entry"}), color = colors.text_dim, span = true})
	}
	for mapping, i in mappings {
		if i == MAPPINGS_SHOWN {
			append(&rows, ui.Table_Row{cells = ui.cells({text = fmt.tprintf("  ... and %d more", len(mappings) - i)}), color = colors.text_dim, span = true})
			break
		}
		entries := fmt.tprintf("root[%03x]", mapping.root_i)
		if mapping.last_i != mapping.root_i {
			entries = fmt.tprintf("root[%03x-%03x]", mapping.root_i, mapping.last_i)
		}
		if mapping.page == m.PAGE_SIZE {
			index := fmt.tprintf("%03x", mapping.first_j)
			if mapping.last_j != mapping.first_j {
				index = fmt.tprintf("%03x-%03x", mapping.first_j, mapping.last_j)
			}
			entries = fmt.tprintf("root[%03x] -> %08x[%s]", mapping.root_i, mapping.table, index)
		}
		size := fmt.tprintf("%d KB", mapping.size >> 10) if mapping.size < 1 << 20 else fmt.tprintf("%d MB", mapping.size >> 20)
		row := ui.Table_Row{cells = ui.cells(
			{text = fmt.tprintf("  %08x-%08x", mapping.va, mapping.va + mapping.size - 1)},
			{text = fmt.tprintf("-> %08x", mapping.pa)},
			{text = size, color = colors.text_dim},
			{text = flag_names(mapping.pte), color = field_color(.Funct)},
			{text = entries if mapping.problem == "" else fmt.tprintf("%s: %s", entries, mapping.problem), color = colors.text_dim if mapping.problem == "" else colors.stopped},
		)}
		append(&rows, row)
	}
	if clay.UI()({layout = {sizing = {height = clay.SizingFixed(8)}}}) {}
	ui.table(clay.ID("MappingsTable"), rows[:], options)
}

// Every valid entry of the table at `root` and the tables it points to,
// in virtual address order, 4 KB neighbours merged.
@(private = "file")
page_mappings :: proc(root: u32) -> [dynamic]Mapping {
	mappings := make([dynamic]Mapping, context.temp_allocator)
	for i in u32(0) ..< 1024 {
		pte, ok := m.ram_read(root + 4 * i, 4)
		if !ok || pte & m.PTE_V == 0 {
			continue
		}
		pa := (pte >> 10) << 12
		if pte & (m.PTE_R | m.PTE_X) != 0 || pte & m.PTE_W != 0 {
			// A leaf: a 4 MB megapage (or a reserved W-without-R entry).
			mapping := Mapping{va = i << 22, pa = pa, size = 4 << 20, page = 4 << 20, pte = pte, root_i = i, last_i = i}
			switch {
			case pte & m.PTE_R == 0 && pte & m.PTE_W != 0:
				mapping.problem = "W without R (reserved)"
			case (pte >> 10) & 0x3ff != 0:
				mapping.problem = "a megapage must be 4 MB aligned"
			}
			if n := len(mappings); n > 0 && continues(mappings[n - 1], mapping) {
				mappings[n - 1].size += mapping.size
				mappings[n - 1].last_i = i
				continue
			}
			append(&mappings, mapping)
			continue
		}
		for j in u32(0) ..< 1024 { // a pointer: the second-level table's pages
			leaf, read := m.ram_read(pa + 4 * j, 4)
			if !read || leaf & m.PTE_V == 0 {
				continue
			}
			page := Mapping{
				va = i << 22 | j << 12,
				pa = (leaf >> 10) << 12,
				size = m.PAGE_SIZE,
				page = m.PAGE_SIZE,
				pte = leaf,
				root_i = i,
				last_i = i,
				table = pa,
				first_j = j,
				last_j = j,
			}
			switch {
			case leaf & (m.PTE_R | m.PTE_W | m.PTE_X) == 0:
				page.problem = "a pointer where only a page can be"
			case leaf & m.PTE_R == 0 && leaf & m.PTE_W != 0:
				page.problem = "W without R (reserved)"
			}
			if n := len(mappings); n > 0 && continues(mappings[n - 1], page) {
				mappings[n - 1].size += m.PAGE_SIZE
				mappings[n - 1].last_j = j
				continue
			}
			append(&mappings, page)
		}
	}
	return mappings
}

// Does page `next` carry on from `run`: the same size of page, the next
// virtual and the next physical one, from the same table, with the same
// flags?
@(private = "file")
continues :: proc(run: Mapping, next: Mapping) -> bool {
	return run.page == next.page && run.problem == "" && next.problem == "" &&
		run.table == next.table && run.pte & 0x3ff == next.pte & 0x3ff &&
		run.va + run.size == next.va && run.pa + run.size == next.pa
}

// The flags set in an entry: "V R W X U G A D" (those that are on).
flag_names :: proc(pte: u32) -> string {
	names := [8]string{"V", "R", "W", "X", "U", "G", "A", "D"}
	text := ""
	for name, bit in names {
		if pte & (1 << u32(bit)) != 0 {
			text = name if text == "" else fmt.tprintf("%s %s", text, name)
		}
	}
	return text if text != "" else "(none)"
}
