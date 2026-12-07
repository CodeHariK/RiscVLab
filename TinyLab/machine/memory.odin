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

// The `size`-byte (1, 2 or 4) little-endian value at `address`: byte 0
// is the lowest. ok is false if it isn't all in RAM. The address needn't
// be a multiple of the size (docs/machine.md: loads and stores may be
// misaligned).
ram_read :: proc(address: u32, size: u32) -> (value: u32, ok: bool) {
	if !in_ram(address, size) {
		return 0, false
	}
	i := address - RAM_BASE
	for b in 0 ..< size {
		value |= u32(ram[i + b]) << (8 * b)
	}
	return value, true
}

// Writes the low `size` bytes of `value` at `address`, lowest byte first.
ram_write :: proc(address: u32, size: u32, value: u32) -> bool {
	if !in_ram(address, size) {
		return false
	}
	i := address - RAM_BASE
	for b in 0 ..< size {
		ram[i + b] = u8(value >> (8 * b))
	}
	return true
}
