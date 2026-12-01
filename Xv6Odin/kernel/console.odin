package kernel

// The console: xv6's kernel/console.c. For now output: consputc, which
// printk uses. Typed input (consoleintr, with line editing) and the read
// and write system calls on the console come with traps and processes.

BACKSPACE :: 0x100 // consputc(BACKSPACE): erase the last character on screen

// Ctrl-x: the byte a terminal sends for it ('P' -> Ctrl-P = 16).
ctrl :: proc "contextless" (x: u8) -> int {
	return int(x - '@')
}

cons: struct {
	lock: Spinlock,
}

// One character to the screen, waiting for the UART. BACKSPACE erases:
// back, a space over the character, back again.
consputc :: proc(c: int) {
	if c == BACKSPACE {
		uartputc_sync('\b')
		uartputc_sync(' ')
		uartputc_sync('\b')
	} else {
		uartputc_sync(u8(c))
	}
}

consoleinit :: proc "contextless" () {
	initlock(&cons.lock, "cons")
	uartinit()
}
