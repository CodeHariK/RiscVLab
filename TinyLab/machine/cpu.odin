package machine

// The CPU: 32 registers of 32 bits and the program counter, and the step
// that runs one instruction: fetch the word at pc, look at its opcode,
// run it, move pc on.

Cpu :: struct {
	x:  [32]u32, // x0..x31; x0 always reads 0
	pc: u32, // the address of the next instruction
}

cpu: Cpu

// Where pc goes after the instruction running now: the next one (pc + 4)
// unless it is a jump or a taken branch, which sets it.
next_pc: u32

// The address a load or store fault was about, for the report.
stop_address: u32

// What the last step did, for --trace (trace.odin): the instruction, the
// register it wrote, the memory it stored to.
Effect :: struct {
	fetched:     bool, // was an instruction fetched at all?
	inst:        u32,
	rd:          u32, // the register written; 0: none
	store_size:  u32, // bytes stored; 0: none
	store_addr:  u32,
	store_value: u32,
}

effect: Effect

// Why the machine stopped. (Until traps come in T3, anything wrong stops
// it.)
Stop :: enum {
	None, // not stopped: go on
	Ebreak, // the program ran `ebreak`: its way to say it is done, for now
	Illegal, // an instruction this machine doesn't have (yet)
	Misaligned_Jump, // a jump or branch to an address that isn't a multiple of 4
	Load_Fault, // a load from an address with nothing there (stop_address)
	Store_Fault, // a store to an address with nothing there (stop_address)
	Fetch_Fault, // pc isn't in RAM
	Step_Limit, // ran --max-steps instructions
}

// The starting state (docs/machine.md: Starting): pc at the program's
// first instruction, sp at the top of RAM, a0 the RAM size, the rest 0.
cpu_reset :: proc(entry: u32) {
	cpu = {}
	cpu.pc = entry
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

// Runs the instruction at pc.
cpu_step :: proc() -> Stop {
	effect = {}
	inst, ok := ram_read(cpu.pc, 4) // code runs from RAM only
	if !ok {
		return .Fetch_Fault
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
	case SYSTEM:
		stop = exec_system(inst)
	case:
		stop = .Illegal
	}
	if stop == .None {
		cpu.pc = next_pc
	}
	return stop
}
