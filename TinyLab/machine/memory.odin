package machine

// RAM: where programs and their data live, from RAM_BASE up (docs/machine.md:
// the memory map). One byte array; the machine is little-endian, so a
// word's lowest byte is at its lowest address.

RAM_BASE :: u32(0x8000_0000)
RAM_SIZE_DEFAULT :: u32(32 * 1024 * 1024) // 32 MB

ram: []u8

ram_init :: proc(size: u32) {
	ram = make([]u8, size)
}

// Is [address, address + size) all inside RAM?
in_ram :: proc(address: u32, size: u32) -> bool {
	return address >= RAM_BASE && u64(address - RAM_BASE) + u64(size) <= u64(len(ram))
}

// The 32-bit word at `address`; ok is false if it isn't all in RAM.
ram_read_u32 :: proc(address: u32) -> (value: u32, ok: bool) {
	if !in_ram(address, 4) {
		return 0, false
	}
	i := address - RAM_BASE
	value = u32(ram[i]) | u32(ram[i + 1]) << 8 | u32(ram[i + 2]) << 16 | u32(ram[i + 3]) << 24
	return value, true
}
