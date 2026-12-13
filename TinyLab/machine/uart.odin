package machine

// The UART: the console (docs/machine.md: UART). A byte written to DATA
// appears on the terminal at once. Typed input waits in uart_input (all
// of --input, typed ahead before the program starts) until the program
// reads DATA; while a byte waits and CONTROL bit 0 is set, the UART asks
// for an interrupt (interrupt_controller.odin).
//
// Each register is reached at its own offset, with a load or store of any
// size (a store's low byte is the one sent). An offset with no register
// is a fault.

UART_BASE :: u32(0xF000_2000)

UART_DATA :: 0x00 // write: send a byte; read: the next typed byte, or 0
UART_STATUS :: 0x04 // bit 0: a typed byte is waiting
UART_CONTROL :: 0x08 // bit 0: interrupt when a typed byte is waiting

uart_control: u32

// Typed input not read yet: uart_input[uart_input_next:].
uart_input: []u8
uart_input_next: int

uart_has_input :: proc() -> bool {
	return uart_input_next < len(uart_input)
}

// Is the UART asking for an interrupt? While a typed byte waits, if the
// program asked for that (CONTROL bit 0).
uart_pending :: proc() -> bool {
	return uart_has_input() && uart_control & 1 != 0
}

// Where a byte written to DATA goes: the front end's choice (tinyemu:
// the terminal; tinydbg: its Console panel). nil: nowhere.
uart_output: proc(c: u8)

uart_load :: proc(offset: u32) -> (value: u32, ok: bool) {
	path_push(.Uart_Load)
	switch offset {
	case UART_DATA:
		if !uart_has_input() {
			return 0, true // nothing typed
		}
		c := uart_input[uart_input_next]
		uart_input_next += 1
		return u32(c), true
	case UART_STATUS:
		return 1 if uart_has_input() else 0, true
	case UART_CONTROL:
		return uart_control, true
	}
	return 0, false
}

uart_store :: proc(offset: u32, value: u32) -> bool {
	path_push(.Uart_Store)
	switch offset {
	case UART_DATA:
		if uart_output != nil {
			uart_output(u8(value))
		}
		return true
	case UART_STATUS:
		return true // read-only: a write does nothing
	case UART_CONTROL:
		uart_control = value & 1
		return true
	}
	return false
}
