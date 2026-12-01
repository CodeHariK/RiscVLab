package kernel

import "base:runtime"

// Where entry.S jumps, in machine mode, on the hart's own stack: xv6's
// kernel/start.c. For now (O1) it only says the kernel is running and
// waits; the machine-mode setup and the jump into supervisor mode come
// in O2.
//
// "c": entry.S calls it as a plain function, with no Odin context; the
// context (allocator, logger: here the runtime's defaults, a nil
// allocator) is made here, for the Odin code it calls.
@(export, link_name = "start")
start :: proc "c" () {
	context = runtime.default_context()
	uart_puts_sync("\nxv6odin kernel is booting\n")
	for {
	}
}
