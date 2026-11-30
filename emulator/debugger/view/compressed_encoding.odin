package view

import "core:fmt"
import rv "../../core"
import disasm "../../disasm"

// A compressed (2-byte) instruction's fields, for the Encoding strip, in
// the C extension's formats (the spec's names):
//
//   CR   funct4 [15:12] | rd/rs1 [11:7] | rs2 [6:2]         | op   c.mv c.add c.jr c.jalr c.ebreak
//   CI   funct3 | imm [12] | rd/rs1 [11:7] | imm [6:2]      | op   c.li c.addi c.lui c.slli c.lwsp ...
//   CSS  funct3 | imm [12:7]           | rs2 [6:2]          | op   c.swsp c.sdsp
//   CIW  funct3 | imm [12:5]           | rd' [4:2]          | op   c.addi4spn
//   CL   funct3 | imm [12:10] | rs1' [9:7] | imm [6:5] | rd' [4:2]  | op   c.lw c.ld
//   CS   funct3 | imm [12:10] | rs1' [9:7] | imm [6:5] | rs2' [4:2] | op   c.sw c.sd
//   CA   funct6 [15:10] | rd'/rs1' [9:7] | funct2 [6:5] | rs2' [4:2] | op   c.sub c.and ...
//   CB   funct3 | offset [12:10] | rs1' [9:7] | offset [6:2] | op       c.beqz c.bnez
//        (and c.srli c.srai c.andi: funct3 | imm [12] | funct2 [11:10] | rd' | imm [6:2] | op)
//   CJ   funct3 | jump target [12:2]                         | op   c.j
//
// op (bits 1..0) is the quadrant: 00, 01 or 10. A primed register (rd',
// rs1', rs2') is 3 bits and means x8 + them (s0, s1, a0..a5). Immediates
// are cut into pieces in odd orders, so each piece is labelled with the
// bits it holds, as the B- and J-type ones are: c.addi16sp's
// "imm[4|6|8:7|5]" means bit 6 of the instruction is imm[4], bit 5 is
// imm[6], and so on.
//
// `ok` = false for an encoding that isn't a valid instruction here.
compressed_encoding_of :: proc(c: u32) -> (encoding: Encoding, ok: bool) {
	full, valid := rv.expand_compressed(c)
	if !valid {
		return {}, false
	}
	funct3 := (c >> 13) & 0b111
	quadrant := fmt.tprintf("quadrant %d", c & 0b11)
	rd := rv.rd(full)

	switch c & 0b11 {
	case 0b00:
		switch funct3 {
		case 0b000:
			encoding.format = "CIW-type"
			add_field(&encoding, 15, 13, "funct3", .Funct)
			add_field(&encoding, 12, 5, "nzuimm[5:4|9:6|2|3]", .Immediate)
			add_short_register(&encoding, c, 4, 2, "rd'", .Rd)
		case 0b010, 0b011, 0b110, 0b111:
			store := funct3 >= 0b110
			encoding.format = "CS-type" if store else "CL-type"
			doubleword := funct3 & 1 == 1
			add_field(&encoding, 15, 13, "funct3", .Funct)
			add_field(&encoding, 12, 10, "uimm[5:3]", .Immediate)
			add_short_register(&encoding, c, 9, 7, "rs1'", .Rs1)
			add_field(&encoding, 6, 5, "uimm[7:6]" if doubleword else "uimm[2|6]", .Immediate)
			if store {
				add_short_register(&encoding, c, 4, 2, "rs2'", .Rs2)
			} else {
				add_short_register(&encoding, c, 4, 2, "rd'", .Rd)
			}
		}
	case 0b01:
		switch funct3 {
		case 0b000, 0b001, 0b010, 0b011:
			encoding.format = "CI-type"
			high, low := "imm[5]", "imm[4:0]"
			if funct3 == 0b011 && rd == 2 {
				high, low = "nzimm[9]", "nzimm[4|6|8:7|5]" // c.addi16sp
			} else if funct3 == 0b011 {
				high, low = "nzimm[17]", "nzimm[16:12]" // c.lui
			}
			add_field(&encoding, 15, 13, "funct3", .Funct)
			add_field(&encoding, 12, 12, high, .Immediate)
			add_field(&encoding, 11, 7, "rd/rs1" if funct3 != 0b010 && !(funct3 == 0b011 && rd != 2) else "rd", .Rd)
			add_field(&encoding, 6, 2, low, .Immediate)
		case 0b100:
			if (c >> 10) & 0b11 != 0b11 {
				// c.srli, c.srai, c.andi
				encoding.format = "CB-type"
				shift := (c >> 10) & 0b11 != 0b10
				add_field(&encoding, 15, 13, "funct3", .Funct)
				add_field(&encoding, 12, 12, "shamt[5]" if shift else "imm[5]", .Immediate)
				add_field(&encoding, 11, 10, "funct2", .Funct)
				add_short_register(&encoding, c, 9, 7, "rd'/rs1'", .Rd)
				add_field(&encoding, 6, 2, "shamt[4:0]" if shift else "imm[4:0]", .Immediate)
			} else {
				encoding.format = "CA-type"
				add_field(&encoding, 15, 10, "funct6", .Funct)
				add_short_register(&encoding, c, 9, 7, "rd'/rs1'", .Rd)
				add_field(&encoding, 6, 5, "funct2", .Funct)
				add_short_register(&encoding, c, 4, 2, "rs2'", .Rs2)
			}
		case 0b101:
			encoding.format = "CJ-type"
			add_field(&encoding, 15, 13, "funct3", .Funct)
			add_field(&encoding, 12, 2, "offset[11|4|9:8|10|6|7|3:1|5]", .Immediate)
		case 0b110, 0b111:
			encoding.format = "CB-type"
			add_field(&encoding, 15, 13, "funct3", .Funct)
			add_field(&encoding, 12, 10, "offset[8|4:3]", .Immediate)
			add_short_register(&encoding, c, 9, 7, "rs1'", .Rs1)
			add_field(&encoding, 6, 2, "offset[7:6|2:1|5]", .Immediate)
		}
	case 0b10:
		switch funct3 {
		case 0b000, 0b010, 0b011:
			encoding.format = "CI-type"
			high, low := "shamt[5]", "shamt[4:0]" // c.slli
			if funct3 == 0b010 {
				high, low = "uimm[5]", "uimm[4:2|7:6]" // c.lwsp
			} else if funct3 == 0b011 {
				high, low = "uimm[5]", "uimm[4:3|8:6]" // c.ldsp
			}
			add_field(&encoding, 15, 13, "funct3", .Funct)
			add_field(&encoding, 12, 12, high, .Immediate)
			add_field(&encoding, 11, 7, "rd/rs1" if funct3 == 0b000 else "rd", .Rd)
			add_field(&encoding, 6, 2, low, .Immediate)
		case 0b100:
			encoding.format = "CR-type"
			add_field(&encoding, 15, 12, "funct4", .Funct)
			add_field(&encoding, 11, 7, "rd/rs1", .Rd)
			add_field(&encoding, 6, 2, "rs2", .Rs2)
		case 0b110, 0b111:
			encoding.format = "CSS-type"
			add_field(&encoding, 15, 13, "funct3", .Funct)
			add_field(&encoding, 12, 7, "uimm[5:2|7:6]" if funct3 == 0b110 else "uimm[5:3|8:6]", .Immediate)
			add_field(&encoding, 6, 2, "rs2", .Rs2)
		}
	}
	add_field(&encoding, 1, 0, "op", .Opcode, quadrant)
	return encoding, true
}

// A 3-bit register field (rd', rs1', rs2'): x8 + its value, named.
@(private = "file")
add_short_register :: proc(encoding: ^Encoding, c: u32, high: u32, low: u32, label: string, kind: Field_Kind) {
	number := 8 + ((c >> low) & 0b111)
	add_field(encoding, high, low, label, kind, fmt.tprintf("%s (x%d)", disasm.register_name(number), number))
}
