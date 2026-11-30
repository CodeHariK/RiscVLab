package disasm

import "core:fmt"
import rv "../core"

// Compressed (2-byte) instructions, as objdump -M no-aliases writes them:
// the c. name and the operands the short form has (c.addi a0,1, not
// addi a0,a0,1). The operands come from expanding it first
// (rv.expand_compressed, the hart's own), so the disassembler can't
// read an instruction differently from the hart. Number styles as for
// the 4-byte ones: shift amounts and c.lui's field in hex, targets as
// addresses, everything else signed decimal. c.nop is written
// "c.addi zero,0", as objdump does with no aliases. All zeros is
// c.unimp; any other invalid one is shown as 2 bytes of data,
// ".short 0x2000".
disassemble_compressed :: proc(buffer: []u8, pc: u64, c: u32) -> string {
	if c == 0 {
		// All zeros: always illegal, on purpose (running into zeroed
		// memory traps at once). objdump calls it c.unimp.
		return fmt.bprintf(buffer, "c.unimp")
	}
	full, ok := rv.expand_compressed(c)
	if !ok {
		return fmt.bprintf(buffer, ".short 0x%04x", c)
	}
	d := register_name(rv.rd(full))
	s1 := register_name(rv.rs1(full))
	s2 := register_name(rv.rs2(full))
	imm := i64(rv.imm_i(full))
	shamt := (full >> 20) & 0x3F
	funct3 := (c >> 13) & 0b111

	switch c & 0b11 {
	case 0b00:
		switch funct3 {
		case 0b000:
			return fmt.bprintf(buffer, "c.addi4spn %s,sp,%d", d, imm)
		case 0b010:
			return fmt.bprintf(buffer, "c.lw %s,%d(%s)", d, imm, s1)
		case 0b011:
			return fmt.bprintf(buffer, "c.ld %s,%d(%s)", d, imm, s1)
		case 0b110:
			return fmt.bprintf(buffer, "c.sw %s,%d(%s)", s2, i64(rv.imm_s(full)), s1)
		case 0b111:
			return fmt.bprintf(buffer, "c.sd %s,%d(%s)", s2, i64(rv.imm_s(full)), s1)
		}
	case 0b01:
		switch funct3 {
		case 0b000:
			return fmt.bprintf(buffer, "c.addi %s,%d", d, imm)
		case 0b001:
			return fmt.bprintf(buffer, "c.addiw %s,%d", d, imm)
		case 0b010:
			return fmt.bprintf(buffer, "c.li %s,%d", d, imm)
		case 0b011:
			if rv.rd(full) == 2 {
				return fmt.bprintf(buffer, "c.addi16sp sp,%d", imm)
			}
			return fmt.bprintf(buffer, "c.lui %s,0x%x", d, full >> 12)
		case 0b100:
			switch (c >> 10) & 0b11 {
			case 0b00:
				return fmt.bprintf(buffer, "c.srli %s,0x%x", d, shamt)
			case 0b01:
				return fmt.bprintf(buffer, "c.srai %s,0x%x", d, shamt)
			case 0b10:
				return fmt.bprintf(buffer, "c.andi %s,%d", d, imm)
			}
			// Register to register: bit 12 picks the 32-bit (w) pair.
			names := [8]string{"c.sub", "c.xor", "c.or", "c.and", "c.subw", "c.addw", "", ""}
			return fmt.bprintf(buffer, "%s %s,%s", names[((c >> 10) & 0b100) | ((c >> 5) & 0b11)], d, s2)
		case 0b101:
			return fmt.bprintf(buffer, "c.j %x", pc + rv.imm_j(full))
		case 0b110:
			return fmt.bprintf(buffer, "c.beqz %s,%x", s1, pc + rv.imm_b(full))
		case 0b111:
			return fmt.bprintf(buffer, "c.bnez %s,%x", s1, pc + rv.imm_b(full))
		}
	case 0b10:
		switch funct3 {
		case 0b000:
			return fmt.bprintf(buffer, "c.slli %s,0x%x", d, shamt)
		case 0b010:
			return fmt.bprintf(buffer, "c.lwsp %s,%d(sp)", d, imm)
		case 0b011:
			return fmt.bprintf(buffer, "c.ldsp %s,%d(sp)", d, imm)
		case 0b100:
			if full == rv.ENCODING_EBREAK {
				return fmt.bprintf(buffer, "c.ebreak")
			}
			if rv.opcode(full) == rv.OPCODE_JALR {
				// c.jr links nothing (rd = zero), c.jalr links in ra.
				return fmt.bprintf(buffer, "%s %s", "c.jr" if rv.rd(full) == 0 else "c.jalr", s1)
			}
			if rv.rs1(full) == 0 {
				return fmt.bprintf(buffer, "c.mv %s,%s", d, s2) // add rd, zero, rs2
			}
			return fmt.bprintf(buffer, "c.add %s,%s", d, s2)
		case 0b110:
			return fmt.bprintf(buffer, "c.swsp %s,%d(sp)", s2, i64(rv.imm_s(full)))
		case 0b111:
			return fmt.bprintf(buffer, "c.sdsp %s,%d(sp)", s2, i64(rv.imm_s(full)))
		}
	}
	return fmt.bprintf(buffer, ".short 0x%04x", c) // (expand_compressed would have refused it)
}
