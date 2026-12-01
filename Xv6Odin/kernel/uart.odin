package kernel

import "base:intrinsics"

// The UART, the serial port the console talks through (xv6's
// kernel/uart.c): a 16550 at 0x10000000, as on QEMU's virt board and in
// the emulator (docs: uart). For now only the part that prints a byte
// and waits for it to go; the driver with interrupts comes in O3.

UART0 :: uintptr(0x1000_0000)

// Registers, as offsets from UART0 (each one byte).
THR :: 0 // transmit holding register: the byte to send
LSR :: 5 // line status register
LSR_TX_IDLE :: 1 << 5 // THR can take another byte

// A UART register: a byte the hardware may change at any time, so every
// read and write goes to it (volatile), never kept in a register.
uart_read :: #force_inline proc "contextless" (register: uintptr) -> u8 {
	return intrinsics.volatile_load((^u8)(UART0 + register))
}

uart_write :: #force_inline proc "contextless" (register: uintptr, value: u8) {
	intrinsics.volatile_store((^u8)(UART0 + register), value)
}

// Sends one byte, waiting until the UART can take it (xv6's
// uartputc_sync): for the kernel's own messages, and for panics, which
// can't wait for interrupts.
uart_putc_sync :: proc "contextless" (c: u8) {
	for uart_read(LSR) & LSR_TX_IDLE == 0 {
	}
	uart_write(THR, c)
}

uart_puts_sync :: proc "contextless" (text: string) {
	for i in 0 ..< len(text) {
		uart_putc_sync(text[i])
	}
}
