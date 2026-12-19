package tinydbg

import m "../machine"

// Which memory an instruction loads or stores: worked out from its bits
// and the registers, before it runs (nothing is changed). For the Memory
// tab (and Devices, later): the next instruction's access is coloured,
// and the dump goes where the program is working.

Access_Kind :: enum {
	None,
	Load,
	Store,
}

Access :: struct {
	kind:    Access_Kind,
	address: u32,
	size:    u32, // 1, 2 or 4 bytes
}

// The access the instruction at pc will make, if it is a load or store
// (its address as the program sees it: virtual when paging is on).
next_access :: proc() -> Access {
	// The instruction is where the fetch will find it: through the page
	// table when paging is on (a user program's pc is a virtual address).
	pc_physical := m.cpu.pc
	if m.paging_on() {
		fetch := m.walk(m.cpu.pc, .Fetch)
		if fetch.ending != .Mapped {
			return {}
		}
		pc_physical = fetch.pa
	}
	inst, ok := m.ram_read(pc_physical, 4)
	if !ok {
		return {}
	}
	base := m.cpu.x[m.rs1(inst)]
	size := u32(1) << (m.funct3(inst) & 0b11) // funct3 bits 1..0: 0 byte, 1 half, 2 word
	switch m.opcode(inst) {
	case m.LOAD:
		return {.Load, base + m.imm_i(inst), size}
	case m.STORE:
		return {.Store, base + m.imm_s(inst), size}
	}
	return {}
}

// True if [address, address + size) and the access share a byte.
access_overlaps :: proc(access: Access, address: u32, size: u32) -> bool {
	return access.kind != .None && address < access.address + access.size && access.address < address + size
}

// The device register at `address` ("UART STATUS"), or "" if there is
// none (RAM, or nothing).
device_register_name :: proc(address: u32) -> string {
	switch {
	case address >= m.INTC_BASE && address < m.INTC_BASE + m.DEVICE_SIZE:
		switch address - m.INTC_BASE {
		case 0x00: return "interrupt controller PENDING"
		case 0x04: return "interrupt controller ENABLE"
		}
		return "interrupt controller (no register there)"
	case address >= m.UART_BASE && address < m.UART_BASE + m.DEVICE_SIZE:
		switch address - m.UART_BASE {
		case m.UART_DATA: return "UART DATA"
		case m.UART_STATUS: return "UART STATUS"
		case m.UART_CONTROL: return "UART CONTROL"
		}
		return "UART (no register there)"
	}
	return ""
}
