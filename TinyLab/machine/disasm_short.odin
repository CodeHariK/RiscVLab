package machine

import "core:fmt"

// The shorthand text, what plain `objdump -d` prints: where an
// instruction is used in a common way, the assembler's name for that
// use (a pseudo-instruction), as in a compiler's output or godbolt:
//
//   addi a0,a5,0        mv a0,a5          copy a register
//   addi a1,zero,4      li a1,4           load a small number
//   addi zero,zero,0    nop               do nothing
//   jalr zero,0(ra)     ret               return
//   jal ra,80000088     jal 80000088      call (ra: where to come back)
//   jal zero,80000074   j 80000074        jump
//   beq t1,zero,...     beqz t1,...       compare with zero
//   csrrs a0,stvec,zero csrr a0,stvec     only read a CSR
//
// Everything else is as `disassemble` writes it. The CPU only ever runs
// the real instruction: this is a way to read the code, not another
// instruction set (tests/compare_disasm.sh checks it against objdump).
disassemble_short :: proc(buffer: []u8, pc: u32, inst: u32) -> string {
	d := REGISTER_NAMES[rd(inst)]
	s1 := REGISTER_NAMES[rs1(inst)]
	s2 := REGISTER_NAMES[rs2(inst)]
	r_d, r_s1, r_s2 := rd(inst), rs1(inst), rs2(inst)
	f3 := funct3(inst)
	imm := i32(imm_i(inst))

	switch opcode(inst) {
	case OP_IMM:
		switch {
		case f3 == 0b000 && r_d == 0 && r_s1 == 0 && imm == 0:
			return fmt.bprintf(buffer, "nop")
		case f3 == 0b000 && r_s1 == 0:
			return fmt.bprintf(buffer, "li %s,%d", d, imm)
		case f3 == 0b000 && imm == 0:
			return fmt.bprintf(buffer, "mv %s,%s", d, s1)
		case f3 == 0b100 && imm == -1:
			return fmt.bprintf(buffer, "not %s,%s", d, s1)
		case f3 == 0b111 && imm == 255:
			return fmt.bprintf(buffer, "zext.b %s,%s", d, s1)
		case f3 == 0b011 && imm == 1:
			return fmt.bprintf(buffer, "seqz %s,%s", d, s1)
		}
	case OP:
		if funct7(inst) == 0b0100000 && f3 == 0b000 && r_s1 == 0 {
			return fmt.bprintf(buffer, "neg %s,%s", d, s2)
		}
		if funct7(inst) == 0 {
			switch {
			case f3 == 0b011 && r_s1 == 0:
				return fmt.bprintf(buffer, "snez %s,%s", d, s2)
			case f3 == 0b010 && r_s2 == 0:
				return fmt.bprintf(buffer, "sltz %s,%s", d, s1)
			case f3 == 0b010 && r_s1 == 0:
				return fmt.bprintf(buffer, "sgtz %s,%s", d, s2)
			}
		}
	case JAL:
		target := pc + imm_j(inst)
		switch r_d {
		case 0:
			return fmt.bprintf(buffer, "j %x", target)
		case 1:
			return fmt.bprintf(buffer, "jal %x", target)
		}
	case JALR:
		if f3 != 0 {
			break
		}
		switch {
		case r_d == 0 && r_s1 == 1 && imm == 0:
			return fmt.bprintf(buffer, "ret")
		case r_d == 0 && imm == 0:
			return fmt.bprintf(buffer, "jr %s", s1)
		case r_d == 0:
			return fmt.bprintf(buffer, "jr %d(%s)", imm, s1)
		case r_d == 1 && imm == 0:
			return fmt.bprintf(buffer, "jalr %s", s1)
		case r_d == 1:
			return fmt.bprintf(buffer, "jalr %d(%s)", imm, s1)
		}
	case BRANCH:
		target := pc + imm_b(inst)
		switch {
		case f3 == 0b000 && r_s2 == 0:
			return fmt.bprintf(buffer, "beqz %s,%x", s1, target)
		case f3 == 0b001 && r_s2 == 0:
			return fmt.bprintf(buffer, "bnez %s,%x", s1, target)
		case f3 == 0b100 && r_s2 == 0:
			return fmt.bprintf(buffer, "bltz %s,%x", s1, target)
		case f3 == 0b100 && r_s1 == 0:
			return fmt.bprintf(buffer, "bgtz %s,%x", s2, target)
		case f3 == 0b101 && r_s2 == 0:
			return fmt.bprintf(buffer, "bgez %s,%x", s1, target)
		case f3 == 0b101 && r_s1 == 0:
			return fmt.bprintf(buffer, "blez %s,%x", s2, target)
		}
	case MISC_MEM:
		if f3 == 0 && inst >> 20 == 0x0ff && r_d == 0 && r_s1 == 0 {
			return fmt.bprintf(buffer, "fence") // fence iorw,iorw
		}
	case SYSTEM:
		if f3 == 0 && funct7(inst) == 0b0001001 && r_d == 0 {
			switch {
			case r_s1 == 0 && r_s2 == 0:
				return fmt.bprintf(buffer, "sfence.vma")
			case r_s2 == 0:
				return fmt.bprintf(buffer, "sfence.vma %s", s1)
			}
			break
		}
		if f3 == 0 {
			break
		}
		csr_buffer: [8]u8
		number := inst >> 20
		csr := csr_name(number)
		if csr == "" {
			csr = fmt.bprintf(csr_buffer[:], "0x%x", number)
		}
		switch {
		case f3 == 0b010 && r_s1 == 0 && number == CSR_TIME:
			return fmt.bprintf(buffer, "rdtime %s", d)
		case f3 == 0b010 && r_s1 == 0 && number == CSR_TIMEH:
			return fmt.bprintf(buffer, "rdtimeh %s", d)
		case f3 == 0b010 && r_s1 == 0:
			return fmt.bprintf(buffer, "csrr %s,%s", d, csr)
		case r_d == 0 && f3 & 0b100 == 0:
			names := [4]string{"", "csrw", "csrs", "csrc"}
			return fmt.bprintf(buffer, "%s %s,%s", names[f3 & 0b11], csr, s1)
		case r_d == 0:
			names := [4]string{"", "csrwi", "csrsi", "csrci"}
			return fmt.bprintf(buffer, "%s %s,%d", names[f3 & 0b11], csr, r_s1)
		}
	}
	return disassemble(buffer, pc, inst)
}
