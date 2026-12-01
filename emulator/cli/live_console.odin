package rvemu

import "core:fmt"
import "core:sys/posix"
import rv "../core"
import devices "../devices"

// rvemu --console: the keyboard goes to the program's UART while it runs,
// as QEMU's -nographic does, so xv6's shell can be used from a terminal.
//
// - When stdin is a terminal, it is put in raw mode for the run: every
//   key goes straight to the program, not echoed (the program echoes),
//   not edited a line at a time, and Ctrl-C, Ctrl-Z, Ctrl-S go to the
//   program too. Ctrl-A x quits (Ctrl-A Ctrl-A sends one Ctrl-A), and the
//   terminal is put back. Output keeps its usual newline handling.
// - When stdin is a pipe or a file, its bytes are typed in as they come,
//   until it ends.
//
// Pacing, at a terminal: the emulator runs as fast as it can, but time an
// idle program skips with wfi (the clock jumps to the next timer alarm)
// is waited out in real time, at QEMU's timebase of 10 MHz: so an idle
// xv6 takes almost no CPU, its clock keeps up with yours (xv6's ticks
// are a tenth of a second, as on QEMU), and a key pressed during the
// wait ends it at once. With a pipe nobody is waiting at a keyboard, so
// nothing is waited out: a scripted run goes at full speed.

// Ticks of mtime per real second: QEMU virt's timebase (docs: timebase).
TIMEBASE_HZ :: u64(10_000_000)

// The longest single wait, so the console stays responsive to the
// terminal (and Ctrl-A x) even if a program sets an alarm far ahead.
LONGEST_WAIT_MS :: u64(200)

CTRL_A :: u8(0x01)

Live_Console :: struct {
	is_terminal: bool, // raw mode was set, and `saved` puts it back
	saved:       posix.termios,
	at_end:      bool, // stdin ended (a pipe or file): stop reading it
	escape:      bool, // the last key was Ctrl-A
}

// Raw mode, if stdin is a terminal; a line on stderr saying how to quit.
live_console_start :: proc() -> Live_Console {
	console: Live_Console
	if !posix.isatty(posix.STDIN_FILENO) {
		return console
	}
	if posix.tcgetattr(posix.STDIN_FILENO, &console.saved) != .OK {
		return console
	}
	raw := console.saved
	raw.c_lflag -= {.ECHO, .ICANON, .ISIG, .IEXTEN}
	raw.c_iflag -= {.IXON}
	raw.c_cc[.VMIN] = 1
	raw.c_cc[.VTIME] = 0
	if posix.tcsetattr(posix.STDIN_FILENO, .TCSANOW, &raw) == .OK {
		console.is_terminal = true
		fmt.eprint("rvemu: console connected (Ctrl-A x quits)\r\n")
	}
	return console
}

// Puts the terminal back as it was.
live_console_stop :: proc(console: ^Live_Console) {
	if console.is_terminal {
		posix.tcsetattr(posix.STDIN_FILENO, .TCSANOW, &console.saved)
		console.is_terminal = false
	}
}

// Between two chunks of steps: waits out `idle_ticks` (time the program
// skipped with wfi) in real time, or less if input comes, and types what
// came into the UART. quit = true after Ctrl-A x.
live_console_poll :: proc(console: ^Live_Console, machine: ^rv.Machine, uart: ^devices.Uart, idle_ticks: u64) -> (quit: bool) {
	wait_ms := min(idle_ticks / (TIMEBASE_HZ / 1000), LONGEST_WAIT_MS) if console.is_terminal else 0
	if console.at_end {
		if wait_ms > 0 {
			posix.poll(nil, 0, i32(wait_ms))
		}
		return false
	}
	fds := [1]posix.pollfd{{fd = posix.STDIN_FILENO, events = {.IN}}}
	if posix.poll(&fds[0], 1, i32(wait_ms)) <= 0 || fds[0].revents == {} {
		return false // nothing typed (or poll was interrupted)
	}
	buffer: [256]u8
	count := posix.read(posix.STDIN_FILENO, &buffer[0], len(buffer))
	if count <= 0 {
		console.at_end = true // end of a pipe or file (or an error)
		return false
	}
	// Ctrl-A starts a console command; everything else is typed.
	typed: [256]u8
	typed_count := 0
	for key in buffer[:count] {
		if console.escape {
			console.escape = false
			switch key {
			case 'x', 'X':
				return true
			case CTRL_A:
				typed[typed_count] = CTRL_A
				typed_count += 1
			}
			continue // any other key after Ctrl-A: nothing
		}
		if key == CTRL_A && console.is_terminal {
			console.escape = true
			continue
		}
		typed[typed_count] = key
		typed_count += 1
	}
	if typed_count > 0 {
		devices.uart_input(uart, typed[:typed_count])
		rv.machine_update_interrupts(machine) // the UART may now raise its line
	}
	return false
}
