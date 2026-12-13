package machine

// The M extension: multiply and divide (R-type, opcode OP, funct7 0000001).
//
// A 32 x 32-bit product needs 64 bits: mul gives its low half, the mulh
// variants its high half, reading rs1 and rs2 as signed or unsigned.
// Odin's 64-bit types work the product out in full; the instruction keeps
// the half it wants.
//
// Division never traps. The spec gives a result for the two awkward
// cases instead: dividing by zero gives a quotient of all ones (-1) and
// leaves the dividend as the remainder; the one signed quotient that
// doesn't fit, -2147483648 / -1, is -2147483648 with remainder 0.
// Otherwise quotients round toward zero (-7 / 2 = -3), so a remainder
// has the dividend's sign (-7 % 2 = -1).

MIN_I32 :: u32(0x8000_0000) // -2147483648

exec_muldiv :: proc(inst: u32) -> Stop {
	path_push(.Exec_Muldiv)
	a := cpu.x[rs1(inst)]
	b := cpu.x[rs2(inst)]
	result: u32
	switch funct3(inst) {
	case 0b000: // mul: the low half, the same signed or unsigned
		result = a * b
	case 0b001: // mulh: signed x signed, the high half
		result = u32((i64(i32(a)) * i64(i32(b))) >> 32)
	case 0b010: // mulhsu: signed rs1 x unsigned rs2
		result = u32((i64(i32(a)) * i64(b)) >> 32)
	case 0b011: // mulhu: unsigned x unsigned
		result = u32((u64(a) * u64(b)) >> 32)
	case 0b100: // div
		switch {
		case b == 0:
			result = 0xffff_ffff
		case a == MIN_I32 && b == 0xffff_ffff:
			result = MIN_I32
		case:
			result = u32(i32(a) / i32(b)) // Odin's / rounds toward zero
		}
	case 0b101: // divu
		result = 0xffff_ffff if b == 0 else a / b
	case 0b110: // rem
		switch {
		case b == 0:
			result = a
		case a == MIN_I32 && b == 0xffff_ffff:
			result = 0
		case:
			result = u32(i32(a) % i32(b)) // Odin's % has the dividend's sign
		}
	case: // 0b111, remu
		result = a if b == 0 else a % b
	}
	reg_write(rd(inst), result)
	return .None
}
