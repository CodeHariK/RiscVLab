package machine

// Pulling the fields out of an instruction. Every instruction is 32 bits;
// the low 7 bits (the opcode) say which kind it is, and the kind says
// where its other fields are. The I-type, the only one so far:
//
//   31           20 19   15 14  12 11    7 6      0
//  |   imm[11:0]   |  rs1  |funct3|  rd   | opcode |   I-type (addi ...)
//
// rd is the register written, rs1 the one read; funct3 picks the
// operation within the opcode. (The other types come with their
// instructions.)

// Opcodes: bits 6..0.
OP_IMM :: 0b0010011 // arithmetic with an immediate: addi ...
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

// The I-type immediate: bits 31..20, a signed 12-bit number (-2048..2047),
// sign-extended to 32 bits. Shifting the instruction right as an i32
// copies its top bit, the sign, into the bits above.
imm_i :: #force_inline proc(inst: u32) -> u32 {
	return u32(i32(inst) >> 20)
}
