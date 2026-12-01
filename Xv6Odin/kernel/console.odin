package kernel

// The console: xv6's kernel/console.c. Output (consputc, which printk
// uses) and typed input (consoleintr: line editing and echo, into a
// buffer). The read and write system calls on the console come with
// processes.

BACKSPACE :: 0x100 // consputc(BACKSPACE): erase the last character on screen

// Ctrl-x: the byte a terminal sends for it ('P' -> Ctrl-P = 16).
ctrl :: proc "contextless" (x: u8) -> int {
	return int(x - '@')
}

INPUT_BUF_SIZE :: 128

cons: struct {
	lock: Spinlock,
	// Typed input, a circular buffer: [r, w) is whole lines ready for
	// consoleread; [w, e) the line being edited.
	buf:  [INPUT_BUF_SIZE]u8,
	r:    u32, // read index
	w:    u32, // write index
	e:    u32, // edit index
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

// A typed byte (from uartintr): line editing, echo, and into the buffer.
// A whole line (or Ctrl-D, or a full buffer) wakes consoleread.
//
//   Ctrl-P     list the processes
//   Ctrl-U     erase the line
//   Ctrl-H, Delete (0x7f)   erase a character
consoleintr :: proc(c: int) {
	acquire(&cons.lock)
	switch c {
	case ctrl('P'):
		procdump()
	case ctrl('U'):
		for cons.e != cons.w && cons.buf[(cons.e - 1) % INPUT_BUF_SIZE] != '\n' {
			cons.e -= 1
			consputc(BACKSPACE)
		}
	case ctrl('H'), 0x7f:
		if cons.e != cons.w {
			cons.e -= 1
			consputc(BACKSPACE)
		}
	case:
		if c != 0 && cons.e - cons.r < INPUT_BUF_SIZE {
			ch := '\n' if c == '\r' else c
			consputc(ch) // echo it back
			cons.buf[cons.e % INPUT_BUF_SIZE] = u8(ch)
			cons.e += 1
			if ch == '\n' || ch == ctrl('D') || cons.e - cons.r == INPUT_BUF_SIZE {
				// A whole line (or end of input): consoleread may have it.
				cons.w = cons.e
				wakeup(&cons.r)
			}
		}
	}
	release(&cons.lock)
}
