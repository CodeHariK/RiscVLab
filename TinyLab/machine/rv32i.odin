package machine

// The base instructions (RV32I): arithmetic, loads and stores, jumps and
// branches, and the SYSTEM ones (ecall, ebreak, and the CSR instructions,
// iret and wfi, which have files of their own).
//
// Registers hold plain 32-bit patterns. Whether a pattern is a signed or
// an unsigned number is up to the instruction: add, sub and the logic
// operations are the same either way; slt and sra read it as signed
// (i32), sltu and srl as unsigned (u32). u32 arithmetic wraps around past
// 0xffffffff, as the hardware's does.

// The operations OP-IMM and OP share; funct3 picks one, and for 0b000
// and 0b101, bit 30 (`alt`) picks the second of a pair.
alu :: proc(f3: u32, alt: bool, a: u32, b: u32) -> u32 {
	shift := b & 31 // shifts use only the low 5 bits: 0..31
	switch f3 {
	case 0b000:
		return a - b if alt else a + b // sub, add
	case 0b001:
		return a << shift // sll
	case 0b010:
		return 1 if i32(a) < i32(b) else 0 // slt: signed compare
	case 0b011:
		return 1 if a < b else 0 // sltu: unsigned compare
	case 0b100:
		return a ~ b // xor
	case 0b101:
		if alt {
			return u32(i32(a) >> shift) // sra: the sign bit fills in from the left
		}
		return a >> shift // srl: zeros fill in
	case 0b110:
		return a | b // or
	case:
		return a & b // and (0b111)
	}
}

// OP-IMM: rd = rs1 <op> the immediate (addi slti sltiu xori ori andi,
// slli srli srai). There is no subi: addi with a negative immediate.
exec_op_imm :: proc(inst: u32) -> Stop {
	path_push(.Exec_Op_Imm)
	f3 := funct3(inst)
	f7 := funct7(inst)
	alt := false
	switch f3 {
	case 0b001: // slli: the immediate is a shift amount; bits 31..25 must be 0
		if f7 != 0 {
			return .Illegal
		}
	case 0b101: // srli (bits 31..25 = 0) or srai (0100000)
		if f7 != 0 && f7 != 0b0100000 {
			return .Illegal
		}
		alt = f7 == 0b0100000
	}
	reg_write(rd(inst), alu(f3, alt, cpu.x[rs1(inst)], imm_i(inst)))
	return .None
}

// OP: rd = rs1 <op> rs2 (add sub sll slt sltu xor srl sra or and).
// funct7 is 0, or 0100000 for sub and sra; 0000001 is multiply and
// divide (rv32m.odin).
exec_op :: proc(inst: u32) -> Stop {
	path_push(.Exec_Op)
	f3 := funct3(inst)
	f7 := funct7(inst)
	if f7 == 0b0000001 {
		return exec_muldiv(inst)
	}
	alt := f7 == 0b0100000
	if !(f7 == 0 || (alt && (f3 == 0b000 || f3 == 0b101))) {
		return .Illegal
	}
	reg_write(rd(inst), alu(f3, alt, cpu.x[rs1(inst)], cpu.x[rs2(inst)]))
	return .None
}

// Loads and stores: the address is rs1 + a signed 12-bit offset; the bus
// (bus.odin) says what is there. A byte or a halfword loaded into a
// 32-bit register is extended: lb and lh copy its top bit (signed), lbu
// and lhu fill with zeros (unsigned).

// LOAD: rd = the 1, 2 or 4 bytes at rs1 + offset.
exec_load :: proc(inst: u32) -> Stop {
	path_push(.Exec_Load)
	address := cpu.x[rs1(inst)] + imm_i(inst)
	size: u32
	signed := false
	switch funct3(inst) {
	case 0b000:
		size, signed = 1, true // lb
	case 0b001:
		size, signed = 2, true // lh
	case 0b010:
		size = 4 // lw
	case 0b100:
		size = 1 // lbu
	case 0b101:
		size = 2 // lhu
	case:
		return .Illegal
	}
	value, stop := vm_load(address, size) // through the page table, if paging is on
	if stop != .None {
		return stop
	}
	if signed {
		value = sign_extend(value, 8 * size)
	}
	reg_write(rd(inst), value)
	return .None
}

// STORE: the low 1, 2 or 4 bytes of rs2 to rs1 + offset (sb sh sw).
exec_store :: proc(inst: u32) -> Stop {
	path_push(.Exec_Store)
	address := cpu.x[rs1(inst)] + imm_s(inst)
	size: u32
	switch funct3(inst) {
	case 0b000:
		size = 1 // sb
	case 0b001:
		size = 2 // sh
	case 0b010:
		size = 4 // sw
	case:
		return .Illegal
	}
	value := cpu.x[rs2(inst)]
	if stop := vm_store(address, size, value); stop != .None {
		return stop
	}
	effect.store_size = size
	effect.store_addr = address
	effect.store_value = value
	return .None
}

// Jumps and branches set next_pc. A target that isn't a multiple of 4 is
// a trap (instruction address misaligned, cause 0, stval the target),
// taken before anything is written: rd keeps its value.

jump_to :: proc(target: u32) -> Stop {
	if target % 4 != 0 {
		fault_address = target
		return .Misaligned_Jump
	}
	next_pc = target
	return .None
}

// jal rd, offset: rd = the return address (pc + 4), jump to pc + offset.
// `call f` is jal ra, f; `j label` is jal zero, label (rd x0: no link).
exec_jal :: proc(inst: u32) -> Stop {
	path_push(.Exec_Jal)
	stop := jump_to(cpu.pc + imm_j(inst))
	if stop == .None {
		reg_write(rd(inst), cpu.pc + 4)
	}
	return stop
}

// jalr rd, offset(rs1): jump to rs1 + offset (bit 0 cleared), rd = pc + 4.
// `ret` is jalr zero, 0(ra). The target is worked out before rd is
// written: rd may be rs1.
exec_jalr :: proc(inst: u32) -> Stop {
	path_push(.Exec_Jalr)
	if funct3(inst) != 0 {
		return .Illegal
	}
	target := (cpu.x[rs1(inst)] + imm_i(inst)) & ~u32(1)
	stop := jump_to(target)
	if stop == .None {
		reg_write(rd(inst), cpu.pc + 4)
	}
	return stop
}

// BRANCH: if rs1 <compare> rs2, jump to pc + offset; else go on. blt and
// bge compare signed, bltu and bgeu unsigned. (bgt, ble and the rest are
// the assembler swapping rs1 and rs2.)
exec_branch :: proc(inst: u32) -> Stop {
	path_push(.Exec_Branch)
	a := cpu.x[rs1(inst)]
	b := cpu.x[rs2(inst)]
	taken: bool
	switch funct3(inst) {
	case 0b000:
		taken = a == b // beq
	case 0b001:
		taken = a != b // bne
	case 0b100:
		taken = i32(a) < i32(b) // blt
	case 0b101:
		taken = i32(a) >= i32(b) // bge
	case 0b110:
		taken = a < b // bltu
	case 0b111:
		taken = a >= b // bgeu
	case:
		return .Illegal // 0b010 and 0b011 are not branches
	}
	if taken {
		return jump_to(cpu.pc + imm_b(inst))
	}
	return .None
}

EBREAK :: 0x00100073

ECALL :: 0x00000073

// SYSTEM: the CSR instructions (funct3 != 0, csr.odin), ecall and ebreak
// (both trap on purpose), iret (trap.odin), wfi (interrupts.odin) and
// sfence.vma (paging.odin).
exec_system :: proc(inst: u32) -> Stop {
	path_push(.Exec_System)
	if funct3(inst) != 0 {
		return exec_csr(inst)
	}
	if funct7(inst) == SFENCE_VMA_FUNCT7 && rd(inst) == 0 {
		return exec_sfence_vma() // sfence.vma rs1, rs2: paging.odin
	}
	switch inst {
	case ECALL:
		return .Ecall
	case EBREAK:
		return .Ebreak
	case IRET:
		return exec_iret()
	case WFI:
		return exec_wfi()
	}
	return .Illegal
}
