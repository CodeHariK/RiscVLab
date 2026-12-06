package machine

// Pulling the fields out of an instruction. Every instruction is 32 bits;
// the low 7 bits (the opcode) say which kind it is, and the kind says
// where its other fields are. The types so far:
//
//   31     25 24   20 19   15 14  12 11    7 6      0
//  |  funct7  |  rs2  |  rs1  |funct3|  rd   | opcode |   R-type (add ...)
//  |      imm[11:0]   |  rs1  |funct3|  rd   | opcode |   I-type (addi ...)
//  |           imm[31:12]             |  rd   | opcode |   U-type (lui, auipc)
//
// rd is the register written, rs1 and rs2 the ones read; funct3 (and for
// R-type funct7) pick the operation within the opcode. The fields sit in
// the same place in every type that has them, so one extractor serves
// all. (The other types come with their instructions.)

// Opcodes: bits 6..0.
OP_IMM :: 0b0010011 // arithmetic with an immediate: addi ...
OP :: 0b0110011 // arithmetic on two registers: add ...
LUI :: 0b0110111 // load upper immediate
AUIPC :: 0b0010111 // add upper immediate to pc
SYSTEM :: 0b1110011 // ecall, ebreak, ...

opcode :: #force_inline proc(inst: u32) -> u32 {
	return inst & 0x7f
}

rd :: #force_inline proc(inst: u32) -> u32 {
	return (inst >> 7) & 0x1f
}

funct3 :: #force_inline proc(inst: u32) -> u32 {
	return (inst >> 12) & 0x7
}

rs1 :: #force_inline proc(inst: u32) -> u32 {
	return (inst >> 15) & 0x1f
}

rs2 :: #force_inline proc(inst: u32) -> u32 {
	return (inst >> 20) & 0x1f
}

funct7 :: #force_inline proc(inst: u32) -> u32 {
	return inst >> 25
}

// The I-type immediate: bits 31..20, a signed 12-bit number (-2048..2047),
// sign-extended to 32 bits. Shifting the instruction right as an i32
// copies its top bit, the sign, into the bits above.
imm_i :: #force_inline proc(inst: u32) -> u32 {
	return u32(i32(inst) >> 20)
}

// The U-type immediate: bits 31..12 as they are, the low 12 bits 0. lui
// and auipc put a number's top 20 bits in place; an addi after them adds
// the low 12.
imm_u :: #force_inline proc(inst: u32) -> u32 {
	return inst & 0xffff_f000
}
