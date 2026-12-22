package tinydbg

import m "../machine"

// The debugger shows memory as the CPU sees it now. With paging on an
// address is virtual: it goes through the page table (m.peek_address:
// any mapped page, whatever it allows, and nothing changes, not even A
// or D). With paging off it is physical.

// The physical address of `address`, if it maps to one.
view_physical :: proc(address: u32) -> (u32, bool) {
	if !m.paging_on() {
		return address, true
	}
	return m.peek_address(address)
}

// `size` bytes (1, 2 or 4) at `address`, from RAM; byte by byte when
// they cross into the next page, which can be anywhere.
view_read :: proc(address: u32, size: u32) -> (value: u32, ok: bool) {
	if address % m.PAGE_SIZE + size <= m.PAGE_SIZE {
		pa := view_physical(address) or_return
		return m.ram_read(pa, size)
	}
	for i in 0 ..< size {
		pa := view_physical(address + i) or_return
		byte_value := m.ram_read(pa, 1) or_return
		value |= byte_value << (8 * i)
	}
	return value, true
}

// Whether there is RAM at `address` (and the `size` bytes after it, at
// most 4), as the CPU sees it.
view_in_ram :: proc(address: u32, size: u32) -> bool {
	_, ok := view_read(address, size)
	return ok
}

// Where `address` is in the program's code (the ELF's addresses, which
// the Source and Disassembly tabs know): itself, or, when paging runs
// that code at another virtual address (a user program at 0x00400000),
// its physical address.
code_address :: proc(address: u32) -> u32 {
	if address >= m.code_start && address < m.code_end || !m.paging_on() {
		return address
	}
	if pa, ok := m.peek_address(address); ok && pa >= m.code_start && pa < m.code_end {
		return pa
	}
	return address
}
