package machine

// Traps (docs/machine.md: Traps): when an instruction goes wrong, or asks
// for the kernel (ecall), the CPU stops what it was doing and runs the
// kernel's handler at stvec. It saves everything the handler could
// disturb on the kernel stack first, in one 144-byte trap frame, so that
// `iret` can put it all back.

// scause values: RISC-V's numbers.
CAUSE_MISALIGNED_FETCH :: 0 // a jump to an address not a multiple of 4
CAUSE_FETCH_ACCESS :: 1 // pc where there is no RAM
CAUSE_ILLEGAL :: 2 // not an instruction this machine has
CAUSE_BREAKPOINT :: 3 // ebreak
CAUSE_LOAD_ACCESS :: 5 // a load from an address with nothing there
CAUSE_STORE_ACCESS :: 7 // a store to an address with nothing there
CAUSE_ECALL_USER :: 8 // ecall in user mode: a system call
CAUSE_ECALL_KERNEL :: 9 // ecall in kernel mode
CAUSE_FETCH_PAGE :: 12 // the page table doesn't let this page run (paging.odin)
CAUSE_LOAD_PAGE :: 13 // or be read
CAUSE_STORE_PAGE :: 15 // or be written
CAUSE_INTERRUPT :: u32(1 << 31) // set in scause for an interrupt
CAUSE_TIMER_INTERRUPT :: CAUSE_INTERRUPT | 5 // 0x80000005
CAUSE_DEVICE_INTERRUPT :: CAUSE_INTERRUPT | 9 // 0x80000009

// The trap frame: pc at 0 (x0's slot: x0 is always 0), xn at 4 * n, the
// status word at 128, then 12 unused bytes so sp stays a multiple of 16.
FRAME_SIZE :: 144
FRAME_STATUS :: 128

// The status word's bits, with sstatus's names and places for them:
STATUS_SPIE :: u32(1 << 5) // SIE was on before the trap
STATUS_SPP :: u32(1 << 8) // the trap came from kernel mode (0: from user mode)

// scause and stval for an instruction that ended with `stop`.
trap_cause :: proc(stop: Stop) -> (cause: u32, value: u32) {
	path_push(.Trap_Cause)
	#partial switch stop {
	case .Misaligned_Jump:
		return CAUSE_MISALIGNED_FETCH, fault_address
	case .Fetch_Fault:
		return CAUSE_FETCH_ACCESS, cpu.pc
	case .Illegal:
		return CAUSE_ILLEGAL, effect.inst // the instruction's bits
	case .Ebreak:
		return CAUSE_BREAKPOINT, 0
	case .Load_Fault:
		return CAUSE_LOAD_ACCESS, fault_address
	case .Store_Fault:
		return CAUSE_STORE_ACCESS, fault_address
	case .Ecall:
		return CAUSE_ECALL_KERNEL if cpu.mode == .Kernel else CAUSE_ECALL_USER, 0
	case .Fetch_Page_Fault:
		return CAUSE_FETCH_PAGE, cpu.pc // the virtual address
	case .Load_Page_Fault:
		return CAUSE_LOAD_PAGE, fault_address
	case .Store_Page_Fault:
		return CAUSE_STORE_PAGE, fault_address
	}
	return 0, 0
}

// What RISC-V calls each cause, for the report.
cause_name :: proc(cause: u32) -> string {
	switch cause {
	case CAUSE_MISALIGNED_FETCH:
		return "instruction address misaligned"
	case CAUSE_FETCH_ACCESS:
		return "instruction access fault"
	case CAUSE_ILLEGAL:
		return "illegal instruction"
	case CAUSE_BREAKPOINT:
		return "breakpoint"
	case CAUSE_LOAD_ACCESS:
		return "load access fault"
	case CAUSE_STORE_ACCESS:
		return "store access fault"
	case CAUSE_ECALL_USER:
		return "ecall from user mode"
	case CAUSE_ECALL_KERNEL:
		return "ecall from kernel mode"
	case CAUSE_FETCH_PAGE:
		return "instruction page fault"
	case CAUSE_LOAD_PAGE:
		return "load page fault"
	case CAUSE_STORE_PAGE:
		return "store page fault"
	case CAUSE_TIMER_INTERRUPT:
		return "timer interrupt"
	case CAUSE_DEVICE_INTERRUPT:
		return "device interrupt"
	}
	return "unknown cause"
}

// Takes a trap (scause and stval are set already), all in one step:
//   1. the stack: from user mode sscratch, from kernel mode the current sp;
//   2. the frame below it: pc, x1..x31 (sp as it was), the status word;
//   3. sp = a0 = the frame, so the handler is an ordinary function
//      trap(frame);
//   4. kernel mode, interrupts off, pc = stvec.
// With paging on, the stack is a virtual address, and the frame is
// written through the page table as kernel-mode stores (paging.odin:
// frame_place), setting A and D.
// false if the frame couldn't be written (not all in RAM, or with paging
// on a page that isn't mapped or doesn't let the kernel write): then
// nothing at all changes, RAM included, and the machine stops.
take_trap :: proc() -> bool {
	path_push(.Take_Trap)
	stack := csrs.sscratch if cpu.mode == .User else cpu.x[2]
	frame := stack - FRAME_SIZE
	if stack < FRAME_SIZE {
		return false
	}
	place, _, result := frame_place(frame, .Store)
	if result != .Ok {
		return false // checked first: a frame half written would be a half change
	}

	status: u32 = 0
	if csrs.sstatus & SSTATUS_SIE != 0 {
		status |= STATUS_SPIE
	}
	if cpu.mode == .Kernel {
		status |= STATUS_SPP
	}
	frame_write(place, frame, cpu.pc)
	for n in u32(1) ..< 32 {
		frame_write(place, frame + 4 * n, cpu.x[n])
	}
	frame_write(place, frame + FRAME_STATUS, status)
	frame_used(place, .Store)

	cpu.x[2] = frame // sp
	cpu.x[10] = frame // a0: the handler's first argument
	cpu.mode = .Kernel
	csrs.sstatus &~= SSTATUS_SIE // interrupts off
	cpu.pc = csrs.stvec
	effect.trapped = true
	return true
}

IRET :: 0x10200073 // RISC-V's sret encoding: `sret` in the assembler

// iret: undoes a trap, from the frame at sp. Loads pc, x1..x31 (sp
// among them, so sp ends as it was before the trap), the mode (SPP) and
// SIE (SPIE). The saved pc's low 2 bits are ignored, as RISC-V reads
// sepc's when every instruction is 4 bytes: a handler that writes pc + 6
// goes on at pc + 4, not in the middle of an instruction. A handler ends with it, sp back at the frame. Kernel mode
// only (from user mode: illegal). The frame is read like a kernel load
// (through the page table, with paging on): if it can't be, it is a load
// page fault (or access fault, not in RAM), and nothing changes.
exec_iret :: proc() -> Stop {
	path_push(.Exec_Iret)
	if cpu.mode != .Kernel {
		return .Illegal
	}
	frame := cpu.x[2]
	// All of it checked first: a fault halfway must leave everything as it was.
	place, bad, result := frame_place(frame, .Load)
	if result != .Ok {
		fault_address = bad
		return .Load_Page_Fault if result == .Page_Fault else .Load_Fault
	}
	saved: [32]u32 // saved[0]: pc (x0's slot), saved[n]: xn
	for n in u32(0) ..< 32 {
		saved[n] = frame_read(place, frame + 4 * n)
	}
	status := frame_read(place, frame + FRAME_STATUS)
	frame_used(place, .Load)

	for n in 1 ..< 32 {
		cpu.x[n] = saved[n]
	}
	cpu.mode = .Kernel if status & STATUS_SPP != 0 else .User
	if status & STATUS_SPIE != 0 {
		csrs.sstatus |= SSTATUS_SIE
	} else {
		csrs.sstatus &~= SSTATUS_SIE
	}
	next_pc = saved[0] & ~u32(3)
	effect.returned = true
	return .None
}
