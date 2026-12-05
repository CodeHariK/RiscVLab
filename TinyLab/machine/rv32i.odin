package machine

// The base instructions (RV32I). So far: addi, and ebreak to stop.

// OP-IMM: rd = rs1 <op> the immediate.
exec_op_imm :: proc(inst: u32) -> Stop {
	a := cpu.x[rs1(inst)]
	imm := imm_i(inst)
	switch funct3(inst) {
	case 0b000: // addi: u32 addition wraps around, as the hardware's does
		reg_write(rd(inst), a + imm)
	case:
		return .Illegal
	}
	return .None
}

EBREAK :: 0x00100073

// SYSTEM: only ebreak for now. (ecall, wfi and iret come with traps.)
exec_system :: proc(inst: u32) -> Stop {
	if inst == EBREAK {
		return .Ebreak
	}
	return .Illegal
}
