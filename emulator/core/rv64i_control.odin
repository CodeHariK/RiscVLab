package rv

// Control transfer: JAL, JALR and the conditional branches.

// Moves execution to `target`. With the C extension instructions can be
// 2 bytes, so a target only has to be 2-byte aligned (IALIGN = 16); an
// odd one raises a trap. (jalr clears bit 0, and jal and branch offsets
// are even, so that can't happen here; without C it could, with bit 1.)
@(private = "file")
jump_to :: proc(cpu: ^Cpu, target: u64) -> Step_Result {
	if target & 0b1 != 0 {
		return trap_make(.Instruction_Address_Misaligned, target)
	}
	cpu.next_pc = target
	return nil
}

// JAL rd, offset: rd = pc + 4 (the next instruction, pc + 2 for a
// compressed one: next_pc before the jump); pc += offset.
exec_jal :: proc(cpu: ^Cpu, instruction: u32) -> Step_Result {
	when DEBUG_RECORD_STEPS {
		step_path_push(cpu, .Exec_Jal)
	}
	link := cpu.next_pc
	target := cpu.pc + imm_j(instruction)
	if trap := jump_to(cpu, target); trap != nil {
		return trap
	}
	reg_write(cpu, rd(instruction), link)
	return nil
}

// JALR rd, offset(rs1): rd = the next instruction (pc + 4, or pc + 2 for
// c.jalr); pc = (rs1 + offset) with bit 0 cleared.
// The target is computed before writing rd, because rd may equal rs1.
exec_jalr :: proc(cpu: ^Cpu, instruction: u32) -> Step_Result {
	when DEBUG_RECORD_STEPS {
		step_path_push(cpu, .Exec_Jalr)
	}
	if funct3(instruction) != 0 {
		return illegal_instruction(instruction)
	}
	link := cpu.next_pc
	target := (reg_read(cpu, rs1(instruction)) + imm_i(instruction)) & ~u64(1)
	if trap := jump_to(cpu, target); trap != nil {
		return trap
	}
	reg_write(cpu, rd(instruction), link)
	return nil
}

// BEQ / BNE / BLT / BGE / BLTU / BGEU rs1, rs2, offset.
// If the comparison holds, pc += offset.
exec_branch :: proc(cpu: ^Cpu, instruction: u32) -> Step_Result {
	when DEBUG_RECORD_STEPS {
		step_path_push(cpu, .Exec_Branch)
	}
	a := reg_read(cpu, rs1(instruction))
	b := reg_read(cpu, rs2(instruction))

	taken: bool
	switch funct3(instruction) {
	case 0b000:
		taken = a == b // BEQ
	case 0b001:
		taken = a != b // BNE
	case 0b100:
		taken = i64(a) < i64(b) // BLT
	case 0b101:
		taken = i64(a) >= i64(b) // BGE
	case 0b110:
		taken = a < b // BLTU
	case 0b111:
		taken = a >= b // BGEU
	case:
		return illegal_instruction(instruction)
	}

	if !taken {
		return nil
	}
	return jump_to(cpu, cpu.pc + imm_b(instruction))
}
