package kernel

import "base:runtime"

// start (start.odin) jumps here in supervisor mode, on every hart:
// xv6's kernel/main.c. Hart 0 sets the kernel up; the others wait for it.
// For now (O2) it only says it got here; the setup comes piece by piece.
//
// "c": reached by mret, not called from Odin, so there is no Odin
// context yet: it is made here (the runtime's defaults, a nil
// allocator), for the Odin code the kernel runs.
main :: proc "c" () {
	context = runtime.default_context()
	if cpuid() == 0 {
		uart_puts_sync("\nxv6odin kernel is booting\n")
		uart_puts_sync("hart 0: in supervisor mode, in main\n")
	}
	for {
	}
}

// This hart's number (xv6's proc.c cpuid): start put it in tp.
cpuid :: proc "contextless" () -> int {
	return int(r_tp())
}
