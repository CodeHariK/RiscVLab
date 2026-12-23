package machine

// The bus: where a load or store goes, by its address (docs/machine.md:
// the memory map). RAM, or a device's registers; anything else is a
// fault. Code is fetched from RAM only (cpu.odin).

DEVICE_SIZE :: u32(0x1000) // each device's address range

bus_load :: proc(address: u32, size: u32) -> (value: u32, ok: bool) {
	path_push(.Bus_Load)
	switch {
	case address >= RAM_BASE && address < RAM_BASE + u32(len(ram)):
		return ram_read(address, size)
	case address >= INTC_BASE && address < INTC_BASE + DEVICE_SIZE:
		return intc_load(address - INTC_BASE)
	case address >= UART_BASE && address < UART_BASE + DEVICE_SIZE:
		return uart_load(address - UART_BASE)
	case address >= DISK_BASE && address < DISK_BASE + DEVICE_SIZE:
		return disk_load(address - DISK_BASE)
	}
	return 0, false
}

bus_store :: proc(address: u32, size: u32, value: u32) -> bool {
	path_push(.Bus_Store)
	switch {
	case address >= RAM_BASE && address < RAM_BASE + u32(len(ram)):
		return ram_write(address, size, value)
	case address >= INTC_BASE && address < INTC_BASE + DEVICE_SIZE:
		return intc_store(address - INTC_BASE, value)
	case address >= UART_BASE && address < UART_BASE + DEVICE_SIZE:
		return uart_store(address - UART_BASE, value)
	case address >= DISK_BASE && address < DISK_BASE + DEVICE_SIZE:
		return disk_store(address - DISK_BASE, value)
	}
	return false
}
