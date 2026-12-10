package machine

// Pulling the fields out of an instruction. Every instruction is 32 bits;
// the low 7 bits (the opcode) say which kind it is, and the kind says
// where its other fields are. The types so far:
//
//   31     25 24   20 19   15 14  12 11    7 6      0
//  |  funct7  |  rs2  |  rs1  |funct3|  rd   | opcode |   R-type (add ...)
//  |      imm[11:0]   |  rs1  |funct3|  rd   | opcode |   I-type (addi ...)
//  |           imm[31:12]             |  rd   | opcode |   U-type (lui, auipc)
//  | imm[11:5]|  rs2  |  rs1  |funct3|imm[4:0]| opcode |   S-type (stores)
//  |imm[12|10:5]|  rs2  |  rs1  |funct3|imm[4:1|11]| opcode |   B-type (branches)
//  | imm[20|10:1|11|19:12]            |  rd   | opcode |   J-type (jal)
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
LOAD :: 0b0000011 // lb lh lw lbu lhu
MISC_MEM :: 0b0001111 // fence
STORE :: 0b0100011 // sb sh sw
BRANCH :: 0b1100011 // beq bne blt bge bltu bgeu
JAL :: 0b1101111 // jump and link
JALR :: 0b1100111 // jump and link register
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

// The S-type immediate: a store's offset, -2048..2047, in two pieces
// (rd's place holds its low 5 bits: a store writes no register).
//   inst bits 31..25 -> imm 11..5, 11..7 -> 4..0
imm_s :: #force_inline proc(inst: u32) -> u32 {
	return sign_extend((inst >> 25) << 5 | (inst >> 7) & 0x1f, 12)
}

// The B-type immediate: a branch's offset from its own pc, -4096..4094.
// Its bits are scattered (so that they sit where the other types keep
// theirs, which makes the hardware simpler); bit 0 is always 0, since
// targets are at least 2-byte aligned in RISC-V, and isn't stored.
//   inst bit 31 -> imm 12 (the sign), 30..25 -> 10..5, 11..8 -> 4..1, 7 -> 11
imm_b :: #force_inline proc(inst: u32) -> u32 {
	imm := (inst >> 31) << 12 | ((inst >> 25) & 0x3f) << 5 | ((inst >> 8) & 0xf) << 1 | ((inst >> 7) & 1) << 11
	return sign_extend(imm, 13)
}

// The J-type immediate: jal's offset from its pc, -1 MB..+1 MB, bit 0
// again not stored.
//   inst bit 31 -> imm 20 (the sign), 30..21 -> 10..1, 20 -> 11, 19..12 -> 19..12
imm_j :: #force_inline proc(inst: u32) -> u32 {
	imm := (inst >> 31) << 20 | ((inst >> 21) & 0x3ff) << 1 | ((inst >> 20) & 1) << 11 | inst & 0xf_f000
	return sign_extend(imm, 21)
}

// Copies bit (bits - 1), the sign of a `bits`-wide number, into the bits
// above it: shift it up to bit 31, then back down as an i32.
sign_extend :: #force_inline proc(value: u32, bits: u32) -> u32 {
	return u32(i32(value << (32 - bits)) >> (32 - bits))
}
