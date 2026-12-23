package machine

// The CPU: 32 registers of 32 bits, the program counter and the mode, and
// the step that runs one instruction: fetch the word at pc, look at its
// opcode, run it, move pc on; or, if it went wrong, take a trap.

// RISC-V's supervisor (S) and user (U) modes: kernel and user here.
Mode :: enum u8 {
	User,
	Kernel,
}

Cpu :: struct {
	x:    [32]u32, // x0..x31; x0 always reads 0
	pc:   u32, // the address of the next instruction
	mode: Mode,
	time: u64, // instructions run so far: the time CSR (interrupts.odin)
}

cpu: Cpu

// Where pc goes after the instruction running now: the next one (pc + 4)
// unless it is a jump or a taken branch, which sets it.
next_pc: u32

// What a failed instruction was about: the address of a load or store
// fault, or a misaligned jump's target. It becomes stval.
fault_address: u32

// What the last step did, for tinyemu's --trace (cli/trace.odin) and the
// debugger: the instruction, the register it wrote, the memory it stored
// to, a trap or an iret, and its path through these functions.
Effect :: struct {
	fetched:     bool, // was an instruction fetched at all?
	inst:        u32,
	rd:          u32, // the register written; 0: none
	store_size:  u32, // bytes stored; 0: none
	store_addr:  u32,
	store_value: u32,
	trapped:     bool, // did it take a trap? (scause and stval say why)
	returned:    bool, // was it an iret?
	waited:      u64, // wfi: how far time jumped
	path:        Path, // the functions it went through (path.odin; the debugger only)
	// With paging on (paging.odin): where the fetch and the store went.
	paged:       bool, // the fetch was translated: fetch_pa is its physical address
	fetch_pa:    u32,
	store_paged: bool, // the store was translated: store_pa is its first byte's
	store_pa:    u32,
}

effect: Effect

// How a step ended. None: fine, go on. Ebreak .. Store_Page_Fault are traps
// (trap.odin): taken, or with no handler yet (stvec 0) the machine stops,
// as it does for Interrupt (an interrupt with no handler). Frame_Fault,
// Wait_Forever and Step_Limit always stop it.
Stop :: enum {
	None, // fine: go on
	Ebreak, // the program ran `ebreak`
	Ecall, // the program ran `ecall`
	Illegal, // an instruction this machine doesn't have
	Misaligned_Jump, // a jump or branch to an address that isn't a multiple of 4
	Load_Fault, // a load from an address with nothing there (fault_address)
	Store_Fault, // a store to an address with nothing there (fault_address)
	Fetch_Fault, // pc isn't in RAM
	Fetch_Page_Fault, // the page table doesn't let pc's page run (paging.odin)
	Load_Page_Fault, // or the load's page be read (fault_address)
	Store_Page_Fault, // or the store's page be written (fault_address)
	Frame_Fault, // a trap couldn't write its frame: the stack isn't RAM (or a kernel-writable page)
	Interrupt, // an interrupt with no handler (stvec 0)
	Wait_Forever, // wfi with nothing left that could wake it
	Step_Limit, // ran --max-steps instructions
}

// The starting state (docs/machine.md: Starting): pc at the program's
// first instruction, sp at the top of RAM, a0 the RAM size, the rest 0.
cpu_reset :: proc(entry: u32) {
	cpu = {}
	cpu.pc = entry
	cpu.mode = .Kernel
	csrs = {}
	csrs.stimecmp = ~u64(0) // no timer interrupt until the kernel sets one
	cpu.x[2] = RAM_BASE + u32(len(ram)) // sp
	cpu.x[10] = u32(len(ram)) // a0
}

// Writes register r; writes to x0 are thrown away, so it stays 0.
reg_write :: proc(r: u32, value: u32) {
	if r != 0 {
		cpu.x[r] = value
		effect.rd = r
	}
}

// Runs the instruction at pc. If it goes wrong, the CPU takes a trap
// (trap.odin) and the next step runs the handler; with no handler yet the
// machine stops, and cpu_step returns why.
cpu_step :: proc() -> Stop {
	effect = {} // (the path too: this step's starts empty)
	path_push(.Cpu_Step)
	cpu.time += 1 // time counts steps: every run is the same
	disk_tick() // a disk command whose time has come finishes (disk.odin)
	// An interrupt waiting? It is taken before the next instruction runs.
	if cause, ok := interrupt_to_take(); ok {
		csrs.scause = cause
		csrs.stval = 0
		if csrs.stvec == 0 {
			return .Interrupt // no handler yet: stop here
		}
		if !take_trap() {
			return .Frame_Fault
		}
		return .None
	}
	stop := execute()
	if stop == .None {
		cpu.pc = next_pc
		return .None
	}
	if stop == .Wait_Forever {
		return stop // not a trap: the machine stops, whatever stvec says
	}
	cause, value := trap_cause(stop)
	csrs.scause = cause
	csrs.stval = value
	if csrs.stvec == 0 {
		return stop // no handler yet: stop here (the report says why)
	}
	if !take_trap() {
		return .Frame_Fault
	}
	return .None
}

// Fetches the instruction at pc and runs it.
execute :: proc() -> Stop {
	path_push(.Execute)
	inst, fetch_stop := vm_fetch(cpu.pc) // through the page table, if paging is on
	if fetch_stop != .None {
		return fetch_stop
	}
	effect.fetched = true
	effect.inst = inst
	next_pc = cpu.pc + 4 // every instruction is 4 bytes
	stop: Stop
	switch opcode(inst) {
	case OP_IMM:
		stop = exec_op_imm(inst)
	case OP:
		stop = exec_op(inst)
	case LUI:
		reg_write(rd(inst), imm_u(inst))
	case AUIPC:
		reg_write(rd(inst), cpu.pc + imm_u(inst))
	case LOAD:
		stop = exec_load(inst)
	case STORE:
		stop = exec_store(inst)
	case BRANCH:
		stop = exec_branch(inst)
	case JAL:
		stop = exec_jal(inst)
	case JALR:
		stop = exec_jalr(inst)
	case MISC_MEM:
		// fence: orders memory accesses for other harts and devices. With
		// one hart that does each access at once, there is nothing to do.
		if funct3(inst) != 0 {
			stop = .Illegal
		}
	case SYSTEM:
		stop = exec_system(inst)
	case:
		stop = .Illegal
	}
	return stop
}
