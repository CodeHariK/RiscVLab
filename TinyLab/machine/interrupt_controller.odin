package machine

// The interrupt controller (docs/machine.md: Interrupt controller): the
// devices' interrupts gathered into one, sip.SEIP. A RISC-V machine has
// the PLIC for this; TinyLab has two registers, a bit per device in each.
//
//   PENDING (0x00, read-only)   which devices ask for attention now
//   ENABLE  (0x04)              which are allowed to interrupt
//
// SEIP is on while PENDING & ENABLE isn't 0. The kernel's handler reads
// PENDING to see which device it was, and deals with it at the device,
// which turns its pending bit off (the UART: by reading its bytes; the
// disk: by ACK).

INTC_BASE :: u32(0xF000_1000)

INTC_PENDING :: 0x00
INTC_ENABLE :: 0x04

DEVICE_UART :: u32(1 << 0)
DEVICE_DISK :: u32(1 << 1)

intc_enable: u32

// PENDING: each device's own "I need attention".
intc_pending :: proc() -> u32 {
	pending: u32 = 0
	if uart_pending() {
		pending |= DEVICE_UART
	}
	if disk.status & DISK_DONE != 0 {
		pending |= DEVICE_DISK // a command finished, not ACKed yet
	}
	return pending
}

intc_load :: proc(offset: u32) -> (value: u32, ok: bool) {
	path_push(.Intc_Load)
	switch offset {
	case INTC_PENDING:
		return intc_pending(), true
	case INTC_ENABLE:
		return intc_enable, true
	}
	return 0, false
}

intc_store :: proc(offset: u32, value: u32) -> bool {
	path_push(.Intc_Store)
	switch offset {
	case INTC_PENDING:
		return true // read-only: a write does nothing
	case INTC_ENABLE:
		intc_enable = value & (DEVICE_UART | DEVICE_DISK)
		return true
	}
	return false
}
