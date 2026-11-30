package rv

import "base:runtime"

// The C extension: compressed instructions, 2 bytes instead of 4.
//
// Each one is a short form of an ordinary instruction: fewer registers
// (often x8..x15 only, in 3 bits), smaller immediates, and rd doubling as
// a source. `c.addi a5, 4` is `addi a5, a5, 4`; `c.mv a5, a0` is
// `add a5, zero, a0`; `ret` is `c.jr ra`, `jalr zero, 0(ra)`. Compilers
// use them wherever they fit, so code is about a quarter smaller.
//
// How to tell: the low 2 bits of every 4-byte instruction are 11. Anything
// else is a 2-byte one, and those 2 bits pick one of three quadrants:
//
//   bits  15..13   12 ..... 2    1..0
//         funct3   operands      quadrant (00, 01, 10; 11 = not compressed)
//
// This hart expands each one to the 4-byte instruction it stands for
// (expand_compressed) and runs that, so nothing else needs to know. The
// one difference is the size: pc moves on by 2, and a jump links to
// pc + 2 (cpu_step sets next_pc; jal / jalr link to it). There are only
// 65536 two-byte values, so every one is expanded once, at startup, into
// a table (compressed_table): running one is then a single read.
//
// RV64C's integer instructions, by quadrant and funct3 (r' = x8 + 3 bits):
//
//   00  000 c.addi4spn  addi rd', sp, nzuimm      010 c.lw   lw rd', off(rs1')
//       011 c.ld        ld rd', off(rs1')         110 c.sw   sw rs2', off(rs1')
//       111 c.sd        sd rs2', off(rs1')
//   01  000 c.addi      addi rd, rd, imm          001 c.addiw addiw rd, rd, imm
//       010 c.li        addi rd, zero, imm        011 c.addi16sp / c.lui
//       100 c.srli c.srai c.andi, c.sub c.xor c.or c.and c.subw c.addw (on rd')
//       101 c.j         jal zero, off             110 c.beqz / 111 c.bnez
//   10  000 c.slli      slli rd, rd, shamt        010 c.lwsp lw rd, off(sp)
//       011 c.ldsp      ld rd, off(sp)            100 c.jr c.mv c.ebreak c.jalr c.add
//       110 c.swsp      sw rs2, off(sp)           111 c.sdsp sd rs2, off(sp)
//
// The floating-point ones (c.fld, c.fsd, c.fldsp, c.fsdsp) need the D
// extension, which this hart doesn't have: they are illegal, like the
// reserved encodings (all zeros, c.addi4spn with 0, c.lui with 0, ...).

// Every 2-byte value's expansion, indexed by the value: the 4-byte
// instruction, or 0 if it is reserved or illegal here (an expansion is
// never 0: its low 2 bits are 11). Values ending in 11 aren't compressed
// and stay 0, unused. 256 KiB, filled before main runs; xv6's hot code
// uses only a few thousand of the entries, which stay in the cache.
compressed_table: [65536]u32

@(init, private = "file")
compressed_table_build :: proc "contextless" () {
	context = runtime.default_context() // init procedures start without one
	for c in u32(0) ..< 65536 {
		if c & 0b11 == 0b11 {
			continue
		}
		if full, ok := expand_compressed(c); ok {
			compressed_table[c] = full
		}
	}
}

// The 4-byte instruction the compressed one `c` (its low 16 bits) stands
// for, from the table; 0 if illegal.
compressed_expansion :: #force_inline proc "contextless" (c: u32) -> u32 {
	#no_bounds_check {
		return compressed_table[c & 0xFFFF]
	}
}

// How long the instruction starting with `raw` (its first 2 bytes, or
// more) is: 2 for a compressed one (low 2 bits not 11), else 4.
instruction_size :: #force_inline proc(raw: u32) -> u64 {
	return 2 if raw & 0b11 != 0b11 else 4
}

// The 4-byte instruction a compressed one stands for. ok = false: the
// encoding is reserved or needs an extension this hart lacks (an
// Illegal_Instruction, with the 2-byte value as mtval).
expand_compressed :: proc(c: u32) -> (instruction: u32, ok: bool) {
	quadrant := c & 0b11
	funct3 := (c >> 13) & 0b111
	rd := (c >> 7) & 0x1F // also rs1, in the full-register forms
	rs2 := (c >> 2) & 0x1F
	rd_short := 8 + ((c >> 2) & 0b111) // rd' / rs2' (bits 4..2)
	rs1_short := 8 + ((c >> 7) & 0b111) // rs1' / rd' (bits 9..7)
	// The 6-bit immediate most forms use: bit 12, then bits 6..2.
	imm6 := c_bits(c, 12, 12, 5) | c_bits(c, 6, 2, 0)

	switch quadrant {
	case 0b00:
		switch funct3 {
		case 0b000: // c.addi4spn: nzuimm[5:4|9:6|2|3] in bits 12..5
			uimm := c_bits(c, 12, 11, 4) | c_bits(c, 10, 7, 6) | c_bits(c, 6, 6, 2) | c_bits(c, 5, 5, 3)
			if uimm == 0 {
				return 0, false // includes the all-zeros instruction
			}
			return encode_i(OPCODE_OP_IMM, rd_short, 0b000, 2, uimm), true
		case 0b010: // c.lw: uimm[5:3] in 12..10, [2] in 6, [6] in 5
			uimm := c_bits(c, 12, 10, 3) | c_bits(c, 6, 6, 2) | c_bits(c, 5, 5, 6)
			return encode_i(OPCODE_LOAD, rd_short, 0b010, rs1_short, uimm), true
		case 0b011: // c.ld: uimm[5:3] in 12..10, [7:6] in 6..5
			uimm := c_bits(c, 12, 10, 3) | c_bits(c, 6, 5, 6)
			return encode_i(OPCODE_LOAD, rd_short, 0b011, rs1_short, uimm), true
		case 0b110: // c.sw
			uimm := c_bits(c, 12, 10, 3) | c_bits(c, 6, 6, 2) | c_bits(c, 5, 5, 6)
			return encode_s(OPCODE_STORE, 0b010, rs1_short, rd_short, uimm), true
		case 0b111: // c.sd
			uimm := c_bits(c, 12, 10, 3) | c_bits(c, 6, 5, 6)
			return encode_s(OPCODE_STORE, 0b011, rs1_short, rd_short, uimm), true
		}
		return 0, false // c.fld, c.fsd (D), and 100 (reserved)

	case 0b01:
		switch funct3 {
		case 0b000: // c.addi (rd = 0: c.nop)
			return encode_i(OPCODE_OP_IMM, rd, 0b000, rd, sign_extend_c(imm6, 6)), true
		case 0b001: // c.addiw (RV64; rd = 0 is reserved)
			if rd == 0 {
				return 0, false
			}
			return encode_i(OPCODE_OP_IMM_32, rd, 0b000, rd, sign_extend_c(imm6, 6)), true
		case 0b010: // c.li
			return encode_i(OPCODE_OP_IMM, rd, 0b000, 0, sign_extend_c(imm6, 6)), true
		case 0b011:
			if rd == 2 {
				// c.addi16sp: nzimm[9] in 12, [4|6|8:7|5] in 6..2
				imm := c_bits(c, 12, 12, 9) | c_bits(c, 6, 6, 4) | c_bits(c, 5, 5, 6) | c_bits(c, 4, 3, 7) | c_bits(c, 2, 2, 5)
				if imm == 0 {
					return 0, false
				}
				return encode_i(OPCODE_OP_IMM, 2, 0b000, 2, sign_extend_c(imm, 10)), true
			}
			// c.lui: nzimm[17] in 12, [16:12] in 6..2, sign-extended
			if imm6 == 0 {
				return 0, false
			}
			return encode_u(OPCODE_LUI, rd, sign_extend_c(imm6, 6) & 0xFFFFF), true
		case 0b100:
			switch (c >> 10) & 0b11 {
			case 0b00: // c.srli
				return encode_i(OPCODE_OP_IMM, rs1_short, 0b101, rs1_short, imm6), true
			case 0b01: // c.srai: srai is srli with bit 10 of its immediate set
				return encode_i(OPCODE_OP_IMM, rs1_short, 0b101, rs1_short, 0x400 | imm6), true
			case 0b10: // c.andi
				return encode_i(OPCODE_OP_IMM, rs1_short, 0b111, rs1_short, sign_extend_c(imm6, 6)), true
			}
			// Register to register, on rd' and rs2'.
			op2 := (c >> 5) & 0b11
			if (c >> 12) & 1 == 0 {
				switch op2 {
				case 0b00:
					return encode_r(OPCODE_OP, rs1_short, 0b000, rs1_short, rd_short, 0x20), true // c.sub
				case 0b01:
					return encode_r(OPCODE_OP, rs1_short, 0b100, rs1_short, rd_short, 0), true // c.xor
				case 0b10:
					return encode_r(OPCODE_OP, rs1_short, 0b110, rs1_short, rd_short, 0), true // c.or
				}
				return encode_r(OPCODE_OP, rs1_short, 0b111, rs1_short, rd_short, 0), true // c.and
			}
			switch op2 {
			case 0b00:
				return encode_r(OPCODE_OP_32, rs1_short, 0b000, rs1_short, rd_short, 0x20), true // c.subw
			case 0b01:
				return encode_r(OPCODE_OP_32, rs1_short, 0b000, rs1_short, rd_short, 0), true // c.addw
			}
			return 0, false // reserved
		case 0b101: // c.j: offset[11|4|9:8|10|6|7|3:1|5] in 12..2
			offset :=
				c_bits(c, 12, 12, 11) |
				c_bits(c, 11, 11, 4) |
				c_bits(c, 10, 9, 8) |
				c_bits(c, 8, 8, 10) |
				c_bits(c, 7, 7, 6) |
				c_bits(c, 6, 6, 7) |
				c_bits(c, 5, 3, 1) |
				c_bits(c, 2, 2, 5)
			return encode_j(OPCODE_JAL, 0, sign_extend_c(offset, 12)), true
		case 0b110, 0b111: // c.beqz, c.bnez: offset[8|4:3] in 12..10, [7:6|2:1|5] in 6..2
			offset := c_bits(c, 12, 12, 8) | c_bits(c, 11, 10, 3) | c_bits(c, 6, 5, 6) | c_bits(c, 4, 3, 1) | c_bits(c, 2, 2, 5)
			branch := u32(0b000) if funct3 == 0b110 else 0b001 // beq / bne
			return encode_b(OPCODE_BRANCH, branch, rs1_short, 0, sign_extend_c(offset, 9)), true
		}

	case 0b10:
		switch funct3 {
		case 0b000: // c.slli
			return encode_i(OPCODE_OP_IMM, rd, 0b001, rd, imm6), true
		case 0b010: // c.lwsp: uimm[5] in 12, [4:2] in 6..4, [7:6] in 3..2; rd = 0 reserved
			if rd == 0 {
				return 0, false
			}
			uimm := c_bits(c, 12, 12, 5) | c_bits(c, 6, 4, 2) | c_bits(c, 3, 2, 6)
			return encode_i(OPCODE_LOAD, rd, 0b010, 2, uimm), true
		case 0b011: // c.ldsp: uimm[5] in 12, [4:3] in 6..5, [8:6] in 4..2
			if rd == 0 {
				return 0, false
			}
			uimm := c_bits(c, 12, 12, 5) | c_bits(c, 6, 5, 3) | c_bits(c, 4, 2, 6)
			return encode_i(OPCODE_LOAD, rd, 0b011, 2, uimm), true
		case 0b100:
			if (c >> 12) & 1 == 0 {
				if rs2 == 0 { // c.jr; rs1 = 0 is reserved
					if rd == 0 {
						return 0, false
					}
					return encode_i(OPCODE_JALR, 0, 0b000, rd, 0), true
				}
				return encode_r(OPCODE_OP, rd, 0b000, 0, rs2, 0), true // c.mv
			}
			if rs2 == 0 {
				if rd == 0 {
					return ENCODING_EBREAK, true // c.ebreak
				}
				return encode_i(OPCODE_JALR, 1, 0b000, rd, 0), true // c.jalr: links in ra
			}
			return encode_r(OPCODE_OP, rd, 0b000, rd, rs2, 0), true // c.add
		case 0b110: // c.swsp: uimm[5:2] in 12..9, [7:6] in 8..7
			uimm := c_bits(c, 12, 9, 2) | c_bits(c, 8, 7, 6)
			return encode_s(OPCODE_STORE, 0b010, 2, rs2, uimm), true
		case 0b111: // c.sdsp: uimm[5:3] in 12..10, [8:6] in 9..7
			uimm := c_bits(c, 12, 10, 3) | c_bits(c, 9, 7, 6)
			return encode_s(OPCODE_STORE, 0b011, 2, rs2, uimm), true
		}
		return 0, false // c.fldsp, c.fsdsp (D)
	}
	return 0, false
}

// Bits high..low of c, moved to start at bit `to`.
@(private = "file")
c_bits :: #force_inline proc(c: u32, high: u32, low: u32, to: u32) -> u32 {
	return ((c >> low) & ((u32(1) << (high - low + 1)) - 1)) << to
}

// `value`'s low `bits` bits as a signed number, all 32 bits of it.
@(private = "file")
sign_extend_c :: #force_inline proc(value: u32, bits: u32) -> u32 {
	shift := 32 - bits
	return u32(i32(value << shift) >> shift)
}

// The 4-byte formats, put together from their fields (the opposite of
// decode.odin). Immediates are given whole; each format picks its bits.
@(private = "file")
encode_r :: proc(opcode, rd, funct3, rs1, rs2, funct7: u32) -> u32 {
	return funct7 << 25 | rs2 << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | opcode
}

@(private = "file")
encode_i :: proc(opcode, rd, funct3, rs1, imm: u32) -> u32 {
	return (imm & 0xFFF) << 20 | rs1 << 15 | funct3 << 12 | rd << 7 | opcode
}

@(private = "file")
encode_s :: proc(opcode, funct3, rs1, rs2, imm: u32) -> u32 {
	return ((imm >> 5) & 0x7F) << 25 | rs2 << 20 | rs1 << 15 | funct3 << 12 | (imm & 0x1F) << 7 | opcode
}

@(private = "file")
encode_b :: proc(opcode, funct3, rs1, rs2, imm: u32) -> u32 {
	return (
		((imm >> 12) & 1) << 31 |
		((imm >> 5) & 0x3F) << 25 |
		rs2 << 20 |
		rs1 << 15 |
		funct3 << 12 |
		((imm >> 1) & 0xF) << 8 |
		((imm >> 11) & 1) << 7 |
		opcode
	)
}

@(private = "file")
encode_u :: proc(opcode, rd, imm20: u32) -> u32 {
	return imm20 << 12 | rd << 7 | opcode
}

@(private = "file")
encode_j :: proc(opcode, rd, imm: u32) -> u32 {
	return (
		((imm >> 20) & 1) << 31 |
		((imm >> 1) & 0x3FF) << 21 |
		((imm >> 11) & 1) << 20 |
		((imm >> 12) & 0xFF) << 12 |
		rd << 7 |
		opcode
	)
}

// ------------------------------------------------------------ fetching

// The rest of a fetch that isn't one plain 4-byte read (cpu_step): the
// instruction to run (expanded, if compressed) and its size. `physical` is
// where the pc really is; `instruction` and `fetched` what reading 4 bytes
// there gave (fetched = false also when the read may have crossed into
// another page). On a fault, its cause and mtval: the address of the half
// that faulted (pc, or pc + 2 for a 4-byte instruction's second half).
//
// Never inlined, and returning plain values: cpu_step runs on every step,
// and only this way does its usual path stay one read and two compares.
fetch_finish :: #force_no_inline proc(
	cpu: ^Cpu,
	bus: ^Bus,
	physical: u64,
	instruction: u32,
	fetched: bool,
) -> (
	expanded: u32,
	size: u64,
	fault: Trap_Cause,
	fault_value: u64,
	ok: bool,
) {
	// The first half: from the 4-byte read, or on its own if that read ran
	// off the end of RAM or may have crossed into another page.
	low := instruction & 0xFFFF
	if !fetched {
		half, in_ram := bus_fetch_half(bus, physical)
		if !in_ram {
			return 0, 0, .Instruction_Access_Fault, cpu.pc, false
		}
		low = half
	}
	if low & 0b11 != 0b11 {
		full := compressed_expansion(low)
		if full == 0 {
			return 0, 0, .Illegal_Instruction, u64(low), false
		}
		return full, 2, {}, 0, true
	}

	// A 4-byte instruction. Starting 2 bytes before a page ends, with
	// paging on, its second half is on the next virtual page, which can be
	// anywhere in RAM, or not mapped: a walk of its own.
	second := physical + 2
	if fetch_paging_on(cpu) && cpu.pc & 0xFFF == 0xFFE {
		walk_fault: Trap_Cause
		walked: bool
		second, walk_fault, walked = fetch_address_paged(cpu, bus, cpu.pc + 2)
		if !walked {
			return 0, 0, walk_fault, cpu.pc + 2, false
		}
	} else if fetched {
		return instruction, 4, {}, 0, true // (cpu_step doesn't send these)
	}
	high, in_ram := bus_fetch_half(bus, second)
	if !in_ram {
		return 0, 0, .Instruction_Access_Fault, cpu.pc + 2, false
	}
	return low | high << 16, 4, {}, 0, true
}
