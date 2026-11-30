package devices

import "core:mem"
import rv "../core"

// The UART: the serial port a program prints through, and later reads
// the keyboard through (xv6's console). The same chip QEMU's `virt` board
// has, an NS16550A, at the same address (rv.UART_BASE), so programs
// written for QEMU print here too.
//
// It is driven entirely by byte loads and stores to its registers
// ("memory-mapped I/O"); there are no special instructions:
//
//   offset  read                         write
//   0       RBR: next received byte      THR: send a byte
//   1       IER: interrupt enable        IER
//   2       ISR: interrupt status        FCR: FIFO control
//   3       LCR: line control            LCR
//   4       MCR: modem control           MCR
//   5       LSR: line status             (ignored)
//   6       MSR: modem status            (ignored)
//   7       SCR: scratch                 SCR
//
// With LCR bit 7 (DLAB) set, offsets 0 and 1 are the divisor latch (the
// baud rate) instead: drivers set it up first. There is no real wire, so
// the baud rate changes nothing.
//
// To print, a program waits until LSR bit 5 (THRE, "transmit holding
// register empty") is 1, then stores the byte to THR. Here sending is
// instant, so THRE is always 1, and the byte goes to `output` (the
// debugger's Console tab, the command-line runner's stdout). Received
// bytes come from `input` (uart_input); LSR bit 0 (DR, "data ready") says
// one is waiting.
//
// Input is typed for a program that is listening. rvemu --input and a
// lesson's "# Input:" line give the bytes before the program starts, but
// a real driver begins by emptying the receive FIFO (xv6's uartinit
// does), which would throw them away. So they count as still being typed
// until the program first shows it listens: it turns on the received-data
// interrupt (IER bit 0), or reads LSR (a polling driver). From then on
// every byte given is in the FIFO at once (`listening`).
//
// Only byte accesses are allowed, as on the real chip's 8-bit bus: a
// wider load or store raises an access fault. Offsets 8..0xff read as 0
// and ignore writes.
//
// Interrupts, so a driver needn't keep polling LSR. IER picks which
// events raise the UART's interrupt line:
//
//   IER bit 0  a byte was received (DR)      ISR reads 0x04 ("received data")
//   IER bit 1  THR is empty: ready to send   ISR reads 0x02 ("THR empty")
//   neither pending                          ISR reads 0x01 ("none")
//
// ISR (offset 2, read) names the one to handle, received data first. The
// received-data one lasts while a byte waits: reading RBR until it's
// empty ends it. The THR-empty one is an event, kept in thre_pending: it
// starts when THR empties (here at once, after every byte sent) and when
// IER bit 1 is turned on while THR is empty; reading ISR when it names
// THR empty, or sending another byte, ends it. (The line-status and
// modem interrupts, IER bits 2 and 3, never happen: no line errors, no
// modem.) The line goes to the PLIC (uart_interrupt), which tells the
// hart.

UART_LSR_DATA_READY :: u8(1 << 0)
UART_LSR_THR_EMPTY :: u8(1 << 5) // THRE: ready for the next byte
UART_LSR_TRANSMITTER_EMPTY :: u8(1 << 6) // TEMT: nothing left to send
UART_LCR_DLAB :: u8(1 << 7) // offsets 0 and 1 are the divisor latch
UART_FCR_CLEAR_RECEIVE :: u8(1 << 1)
UART_IER_RECEIVED :: u8(1 << 0) // interrupt when a byte arrives
UART_IER_THR_EMPTY :: u8(1 << 1) // interrupt when ready to send
UART_ISR_NONE :: u8(0x01) // bit 0: no interrupt pending
UART_ISR_THR_EMPTY :: u8(0x02)
UART_ISR_RECEIVED :: u8(0x04)

Uart :: struct {
	registers:  Uart_Registers,
	// Every byte sent so far (THR writes), oldest first.
	output:     [dynamic]u8,
	// Bytes typed for the program; the next one to read is input[input_read].
	input:      [dynamic]u8,
	input_read: int,
}

// The registers that hold a value (the rest are worked out on reading).
Uart_Registers :: struct {
	ier, fcr, lcr, mcr, scr: u8,
	divisor_low, divisor_high: u8,
	// The THR-empty interrupt has happened and not been handled yet (see
	// above). Kept with the registers, so undo puts it back too.
	thre_pending: bool,
	// The program has turned on the received-data interrupt or read LSR:
	// the bytes typed for it have arrived (see above). Undo puts it back.
	listening:    bool,
}

// What undo needs to put the UART back: the registers, how much had been
// sent (undoing a THR write takes its byte back off `output`) and read.
@(private = "file")
Uart_Saved :: struct {
	registers:     Uart_Registers,
	output_length: u32,
	input_read:    u32,
}
#assert(size_of(Uart_Saved) <= rv.DEVICE_STATE_SIZE)

// Creates a UART at rv.UART_BASE and attaches it to the bus, which frees
// it in bus_destroy. The pointer is for reading `output` and calling
// uart_input; nil if the bus has no room or the range is taken.
uart_attach :: proc(bus: ^rv.Bus) -> ^Uart {
	uart := new(Uart)
	device := rv.Device {
		name    = "uart",
		base    = rv.UART_BASE,
		size    = rv.UART_SIZE,
		data    = uart,
		load    = uart_load,
		peek    = uart_peek,
		store   = uart_store,
		save    = uart_save,
		restore = uart_restore,
		destroy = uart_destroy,
	}
	if !rv.bus_attach(bus, device) {
		uart_destroy(uart)
		return nil
	}
	return uart
}

// Bytes for the program to read, e.g. keys typed in a console. They
// arrive once the program listens (see above).
uart_input :: proc(uart: ^Uart, bytes: []u8) {
	append(&uart.input, ..bytes)
}

// How many received bytes wait in the FIFO, unread; and how many more are
// typed but haven't arrived, because the program isn't listening yet.
uart_waiting :: proc(uart: ^Uart) -> (waiting: int, still_typed: int) {
	if uart.registers.listening {
		return len(uart.input) - uart.input_read, 0
	}
	return 0, len(uart.input) - uart.input_read
}

// A received byte waits in RBR.
@(private = "file")
uart_has_byte :: #force_inline proc(uart: ^Uart) -> bool {
	return uart.registers.listening && uart.input_read < len(uart.input)
}

// The UART's interrupt line: an enabled interrupt is pending (the PLIC's
// source 10 on QEMU's virt board, which xv6 assumes).
uart_interrupt :: proc(uart: ^Uart) -> bool {
	return uart_isr_id(uart) != UART_ISR_NONE
}

// The interrupt ISR names: received data first, then THR empty, else
// none (bits 3:0 of ISR).
@(private = "file")
uart_isr_id :: proc(uart: ^Uart) -> u8 {
	registers := &uart.registers
	if registers.ier & UART_IER_RECEIVED != 0 && uart_has_byte(uart) {
		return UART_ISR_RECEIVED
	}
	if registers.ier & UART_IER_THR_EMPTY != 0 && registers.thre_pending {
		return UART_ISR_THR_EMPTY
	}
	return UART_ISR_NONE
}

// The name of the register at `offset`, as a load (`writing` = false) or
// store would see it, for the debugger: "THR", "LSR", "DLL", ...
uart_register_name :: proc(uart: ^Uart, offset: u64, writing: bool) -> string {
	divisor := uart.registers.lcr & UART_LCR_DLAB != 0
	switch offset {
	case 0:
		if divisor {
			return "DLL"
		}
		return "THR" if writing else "RBR"
	case 1:
		return "DLM" if divisor else "IER"
	case 2:
		return "FCR" if writing else "ISR"
	case 3:
		return "LCR"
	case 4:
		return "MCR"
	case 5:
		return "LSR"
	case 6:
		return "MSR"
	case 7:
		return "SCR"
	}
	return ""
}

// A program's load: what peek shows, and reading RBR also takes the byte.
@(private = "file")
uart_load :: proc(data: rawptr, offset: u64, size: u64, now: u64) -> (value: u64, ok: bool) {
	uart := (^Uart)(data)
	value = uart_peek(data, offset, size, now) or_return
	// Reading RBR takes the byte: the next read gets the one after it.
	if offset == 0 && uart.registers.lcr & UART_LCR_DLAB == 0 && uart_has_byte(uart) {
		uart.input_read += 1
	}
	// Reading LSR: a polling driver listening. The typed bytes arrive
	// (this read still shows the line as it was).
	if offset == 5 {
		uart.registers.listening = true
	}
	// Reading ISR when it names THR empty is how a driver says "seen":
	// that interrupt ends. (Received data ends only by reading RBR.)
	if offset == 2 && u8(value) & 0x0F == UART_ISR_THR_EMPTY {
		uart.registers.thre_pending = false
	}
	return value, true
}

// What a load of the register at `offset` would return, without the
// load's side effect (taking a received byte). Bytes only.
@(private = "file")
uart_peek :: proc(data: rawptr, offset: u64, size: u64, _: u64) -> (value: u64, ok: bool) {
	if size != 1 {
		return 0, false
	}
	uart := (^Uart)(data)
	registers := &uart.registers
	divisor := registers.lcr & UART_LCR_DLAB != 0
	switch offset {
	case 0:
		// DLAB set: the divisor's low byte. Otherwise RBR: the next byte
		// received, or 0 if nothing is waiting (LSR bit 0 says which).
		if divisor {
			return u64(registers.divisor_low), true
		}
		if uart_has_byte(uart) {
			return u64(uart.input[uart.input_read]), true
		}
		return 0, true
	case 1:
		// DLAB set: the divisor's high byte. Otherwise IER.
		return u64(registers.divisor_high if divisor else registers.ier), true
	case 2:
		// ISR, the interrupt status (FCR is write-only at this offset):
		// which interrupt to handle (uart_isr_id), 0x01 for none. Bits
		// 7:6 = 11 once FIFOs are on (FCR bit 0), which is how a driver
		// tells a 16550 from the older, FIFO-less 16450.
		fifos: u8 = 0xC0 if registers.fcr & 1 != 0 else 0
		return u64(uart_isr_id(uart) | fifos), true
	case 3:
		return u64(registers.lcr), true // byte format, and DLAB in bit 7
	case 4:
		return u64(registers.mcr), true // modem lines: stored, no effect
	case 5:
		// LSR, the line status. Sending is instant here, so THR is always
		// empty (bit 5, THRE) and nothing is being sent (bit 6, TEMT).
		// Bit 0 (DR) when a received byte is waiting in RBR.
		status := UART_LSR_THR_EMPTY | UART_LSR_TRANSMITTER_EMPTY
		if uart_has_byte(uart) {
			status |= UART_LSR_DATA_READY
		}
		return u64(status), true
	case 7:
		return u64(registers.scr), true // scratch: holds whatever was written
	}
	return 0, true // MSR (no modem lines) and the unused offsets
}

// A program's store to the register at `offset`. Bytes only.
@(private = "file")
uart_store :: proc(data: rawptr, offset: u64, size: u64, value: u64, _: u64) -> (ok: bool) {
	if size != 1 {
		return false
	}
	uart := (^Uart)(data)
	registers := &uart.registers
	byte_value := u8(value)
	divisor := registers.lcr & UART_LCR_DLAB != 0
	switch offset {
	case 0:
		// DLAB set: the divisor's low byte. Otherwise THR: send the byte,
		// which lands in `output` at once (no wire to wait for). Writing
		// THR ends a THR-empty interrupt, and THR empties again at once,
		// which starts a new one: ready for the next byte.
		if divisor {
			registers.divisor_low = byte_value
		} else {
			append(&uart.output, byte_value)
			registers.thre_pending = true
		}
	case 1:
		// DLAB set: the divisor's high byte. Otherwise IER: only its low
		// 4 bits exist (received data, transmitter empty, line status,
		// modem status interrupts).
		if divisor {
			registers.divisor_high = byte_value
		} else {
			// Turning on the THR-empty interrupt while THR is empty (here
			// always) raises it at once: a driver enables it to be told
			// it may send.
			if byte_value & UART_IER_THR_EMPTY != 0 && registers.ier & UART_IER_THR_EMPTY == 0 {
				registers.thre_pending = true
			}
			registers.ier = byte_value & 0x0F
			if byte_value & UART_IER_RECEIVED != 0 {
				registers.listening = true // the typed bytes arrive
			}
		}
	case 2:
		// FCR: bit 0 turns the FIFOs on (ISR shows it); bit 1 empties the
		// receive FIFO. (Bit 2, clearing the transmit FIFO, has nothing to
		// clear: sending is instant.)
		registers.fcr = byte_value
		if byte_value & UART_FCR_CLEAR_RECEIVE != 0 && registers.listening {
			uart.input_read = len(uart.input) // drop what arrived and wasn't read
		}
	case 3:
		registers.lcr = byte_value
	case 4:
		registers.mcr = byte_value
	case 7:
		registers.scr = byte_value
	}
	return true // LSR, MSR and the unused offsets ignore writes
}

@(private = "file")
uart_save :: proc(data: rawptr) -> rv.Device_State {
	uart := (^Uart)(data)
	saved := Uart_Saved {
		registers     = uart.registers,
		output_length = u32(len(uart.output)),
		input_read    = u32(uart.input_read),
	}
	state: rv.Device_State
	mem.copy(&state, &saved, size_of(saved))
	return state
}

@(private = "file")
uart_restore :: proc(data: rawptr, state: rv.Device_State) {
	uart := (^Uart)(data)
	saved: Uart_Saved
	state := state
	mem.copy(&saved, &state, size_of(saved))
	uart.registers = saved.registers
	resize(&uart.output, int(saved.output_length))
	uart.input_read = int(saved.input_read)
}

@(private = "file")
uart_destroy :: proc(data: rawptr) {
	uart := (^Uart)(data)
	delete(uart.output)
	delete(uart.input)
	free(uart)
}
