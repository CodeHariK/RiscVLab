package kernel

import "base:intrinsics"

// The low-level driver for the 16550a UART, the serial port the console
// uses: xv6's kernel/uart.c. Its registers are memory-mapped at UART0
// (0x10000000 on QEMU's virt board and in the emulator; docs: uart).
//
// For now the setup and the output that waits (uartputc_sync, for the
// kernel's own messages). Output by interrupt (uartwrite, for processes'
// write calls) and input (uartintr) need traps and sleeping: they come in
// O5.

UART0 :: uintptr(0x1000_0000)

// Registers, as offsets from UART0, one byte each. Some mean one thing to
// a read and another to a write. (http://byterunner.com/16550.html)
RHR :: 0 // receive holding register: an input byte
THR :: 0 // transmit holding register: an output byte
IER :: 1 // interrupt enable
IER_RX_ENABLE :: 1 << 0 // interrupt when a byte arrives
IER_TX_ENABLE :: 1 << 1 // interrupt when THR is empty
FCR :: 2 // FIFO control
FCR_FIFO_ENABLE :: 1 << 0
FCR_FIFO_CLEAR :: 3 << 1 // empty both FIFOs
ISR :: 2 // interrupt status
LCR :: 3 // line control
LCR_EIGHT_BITS :: 3 << 0
LCR_BAUD_LATCH :: 1 << 7 // offsets 0 and 1 set the baud rate
LSR :: 5 // line status
LSR_RX_READY :: 1 << 0 // a byte waits in RHR
LSR_TX_IDLE :: 1 << 5 // THR can take another byte

// A register: a byte the hardware may change at any time, so every read
// and write really goes to it (volatile), never kept in a register.
uart_read :: #force_inline proc "contextless" (register: uintptr) -> u8 {
	return intrinsics.volatile_load((^u8)(UART0 + register))
}

uart_write :: #force_inline proc "contextless" (register: uintptr, value: u8) {
	intrinsics.volatile_store((^u8)(UART0 + register), value)
}

uartinit :: proc "contextless" () {
	uart_write(IER, 0x00) // interrupts off
	uart_write(LCR, LCR_BAUD_LATCH) // set the baud rate...
	uart_write(0, 0x03) // divisor 3: 38.4K baud (low byte)
	uart_write(1, 0x00) // (high byte)
	uart_write(LCR, LCR_EIGHT_BITS) // ...done; 8 bits, no parity
	uart_write(FCR, FCR_FIFO_ENABLE | FCR_FIFO_CLEAR) // FIFOs reset and on
	uart_write(IER, IER_TX_ENABLE | IER_RX_ENABLE) // interrupts for both ways
	initlock(&tx_lock, "uart")
}

// For output by interrupt (uartwrite, O5).
tx_lock: Spinlock

// Sends one byte, spinning until the UART can take it: for the kernel's
// printk and for echoing typed characters, which can't wait for an
// interrupt. Once a panic has printed its message (panicked), every
// other hart that tries to print stops here, so the message stays
// readable.
uartputc_sync :: proc(c: u8) {
	if !intrinsics.volatile_load(&panicking) {
		push_off()
	}
	if intrinsics.volatile_load(&panicked) {
		for {
		}
	}
	for uart_read(LSR) & LSR_TX_IDLE == 0 {
	}
	uart_write(THR, c)
	if !intrinsics.volatile_load(&panicking) {
		pop_off()
	}
}
