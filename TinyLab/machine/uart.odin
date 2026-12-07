package machine

import "core:os"

// The UART: the console (docs/machine.md: UART). So far only output: a
// byte written to DATA appears on the terminal at once. Typed input and
// the interrupt come in T4.
//
// Each register is reached at its own offset, with a load or store of any
// size (a store's low byte is the one sent). An offset with no register
// is a fault.

UART_BASE :: u32(0xF000_2000)

UART_DATA :: 0x00 // write: send a byte; read: the next typed byte, or 0
UART_STATUS :: 0x04 // bit 0: a typed byte is waiting
UART_CONTROL :: 0x08 // bit 0: interrupt when a typed byte is waiting

uart_control: u32

// Did the program's output end in the middle of a line? (So the stop
// report starts on a line of its own.)
uart_line_open: bool

uart_load :: proc(offset: u32) -> (value: u32, ok: bool) {
	switch offset {
	case UART_DATA:
		return 0, true // nothing typed (input: T4)
	case UART_STATUS:
		return 0, true
	case UART_CONTROL:
		return uart_control, true
	}
	return 0, false
}

uart_store :: proc(offset: u32, value: u32) -> bool {
	switch offset {
	case UART_DATA:
		c := u8(value)
		os.write(os.stdout, []u8{c})
		uart_line_open = c != '\n'
		return true
	case UART_STATUS:
		return true // read-only: a write does nothing
	case UART_CONTROL:
		uart_control = value & 1
		return true
	}
	return false
}
