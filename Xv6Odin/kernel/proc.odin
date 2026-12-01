package kernel

// Per-CPU state (xv6's kernel/proc.h and proc.c). For now only what locks
// need; the process table, the scheduler's context and the rest come with
// processes (O6).

Cpu :: struct {
	noff:   int, // depth of push_off() nesting
	intena: bool, // were interrupts on before push_off()?
}

cpus: [NCPU]Cpu

// This hart's number: start put it in tp. Interrupts must be off, so the
// process can't move to another hart while using the answer (later).
cpuid :: proc "contextless" () -> int {
	return int(r_tp())
}

// This hart's Cpu. Interrupts must be off.
mycpu :: proc "contextless" () -> ^Cpu {
	return &cpus[cpuid()]
}
