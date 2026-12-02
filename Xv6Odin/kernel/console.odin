package kernel

// The console: xv6's kernel/console.c. Output (consputc, which printk
// uses), typed input (consoleintr: line editing and echo, into a
// buffer), and the console as a device file (devsw[CONSOLE]): read and
// write system calls on it go to consoleread and consolewrite.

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
	// read and write on the console device.
	devsw[CONSOLE].read = consoleread
	devsw[CONSOLE].write = consolewrite
}

// A write to the console: the bytes at `src` to the UART, 32 at a time.
// The bytes written.
consolewrite :: proc(user: bool, src: uintptr, n: int) -> int {
	buf: [32]u8
	i := 0
	for i < n {
		nn := min(len(buf), n - i)
		if either_copyin(&buf, user, src + uintptr(i), uintptr(nn)) == -1 {
			break
		}
		uartwrite(buf[:nn])
		i += nn
	}
	return i
}

// A read from the console: up to n bytes of typed input to `dst`, at most
// one line; sleeps until a whole line has been typed. Ctrl-D at the start
// of a line is the end of the input (0 bytes). The bytes read, or -1 if
// the process is killed while waiting.
consoleread :: proc(user: bool, dst: uintptr, n: int) -> int {
	target := n
	left := n
	to := dst
	acquire(&cons.lock)
	for left > 0 {
		// Wait for consoleintr to put a line in the buffer.
		for cons.r == cons.w {
			if killed(myproc()) {
				release(&cons.lock)
				return -1
			}
			sleep_prepare(&cons.r)
			release(&cons.lock)
			sleep()
			acquire(&cons.lock)
		}
		c := cons.buf[cons.r % INPUT_BUF_SIZE]
		cons.r += 1

		if int(c) == ctrl('D') {
			// The end of the input. After some bytes, keep the Ctrl-D for
			// the next read, so it gets 0.
			if left < target {
				cons.r -= 1
			}
			break
		}
		cbuf := c
		if either_copyout(user, to, &cbuf, 1) == -1 {
			break
		}
		to += 1
		left -= 1
		if c == '\n' {
			break // a whole line: back to the reader
		}
	}
	release(&cons.lock)
	return target - left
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
