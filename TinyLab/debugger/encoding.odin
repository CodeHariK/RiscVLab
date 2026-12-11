package tinydbg

import "core:fmt"
import "core:strings"
import m "../machine"

// Splits an instruction into its encoding fields (opcode, rd, rs1, rs2,
// funct3 / funct7, the immediate's pieces) for the Encoding panel,
// following the R / I / S / B / U / J types drawn at the top of
// machine/decode.odin. (RiscVLab's debugger's, for RV32 and TinyLab's
// instructions.)
//
// B- and J-type immediates are split into the pieces the hardware
// scatters across the word, each labelled with the immediate bits it
// holds, so the strange-looking layout can be read off directly.

// What a field is; each kind has its own colour (field_colors.odin).
Field_Kind :: enum {
	Opcode,
	Rd,
	Rs1,
	Rs2,
	Funct,
	Immediate,
	Csr,
	Unknown,
}

Encoding_Field :: struct {
	high:  u32, // highest bit of the field (31..0)
	low:   u32, // lowest bit
	label: string,
	kind:  Field_Kind,
}

MAX_FIELDS :: 8

Encoding :: struct {
	format:      string, // "R-type", ...
	fields:      [MAX_FIELDS]Encoding_Field,
	field_count: int,
}

encoding_of :: proc(inst: u32) -> Encoding {
	encoding: Encoding
	switch m.opcode(inst) {
	case m.OP:
		r_type(&encoding)
	case m.OP_IMM:
		if f3 := m.funct3(inst); f3 == 0b001 || f3 == 0b101 {
			shift_type(&encoding) // slli, srli, srai
		} else {
			i_type(&encoding)
		}
	case m.LOAD, m.JALR:
		i_type(&encoding)
	case m.MISC_MEM:
		fence_type(&encoding)
	case m.SYSTEM:
		if m.funct3(inst) != 0 {
			csr_type(&encoding, m.funct3(inst) & 0b100 != 0)
		} else {
			system_type(&encoding)
		}
	case m.STORE:
		encoding.format = "S-type"
		add_field(&encoding, 31, 25, "imm[11:5]", .Immediate)
		add_source_registers(&encoding)
		add_field(&encoding, 11, 7, "imm[4:0]", .Immediate)
		add_field(&encoding, 6, 0, "opcode", .Opcode)
	case m.BRANCH:
		encoding.format = "B-type"
		add_field(&encoding, 31, 31, "imm[12]", .Immediate)
		add_field(&encoding, 30, 25, "imm[10:5]", .Immediate)
		add_source_registers(&encoding)
		add_field(&encoding, 11, 8, "imm[4:1]", .Immediate)
		add_field(&encoding, 7, 7, "imm[11]", .Immediate)
		add_field(&encoding, 6, 0, "opcode", .Opcode)
	case m.LUI, m.AUIPC:
		encoding.format = "U-type"
		add_field(&encoding, 31, 12, "imm[31:12]", .Immediate)
		add_field(&encoding, 11, 7, "rd", .Rd)
		add_field(&encoding, 6, 0, "opcode", .Opcode)
	case m.JAL:
		encoding.format = "J-type"
		add_field(&encoding, 31, 31, "imm[20]", .Immediate)
		add_field(&encoding, 30, 21, "imm[10:1]", .Immediate)
		add_field(&encoding, 20, 20, "imm[11]", .Immediate)
		add_field(&encoding, 19, 12, "imm[19:12]", .Immediate)
		add_field(&encoding, 11, 7, "rd", .Rd)
		add_field(&encoding, 6, 0, "opcode", .Opcode)
	case:
		encoding.format = "unknown"
		add_field(&encoding, 31, 7, "?", .Unknown)
		add_field(&encoding, 6, 0, "opcode", .Opcode)
	}
	return encoding
}

// The field's bits, as a number.
field_value :: proc(inst: u32, field: Encoding_Field) -> u32 {
	width := field.high - field.low + 1
	mask := u32((u64(1) << width) - 1)
	return (inst >> field.low) & mask
}

// The field's bits as a binary string, e.g. "00101".
field_bits_text :: proc(inst: u32, field: Encoding_Field) -> string {
	builder := strings.builder_make(context.temp_allocator)
	for bit := int(field.high); bit >= int(field.low); bit -= 1 {
		digit: u8 = '1' if (inst >> u32(bit)) & 1 != 0 else '0'
		strings.write_byte(&builder, digit)
	}
	return strings.to_string(builder)
}

// What the field means: register name, opcode name, CSR name, or the number.
field_value_text :: proc(inst: u32, field: Encoding_Field) -> string {
	value := field_value(inst, field)
	switch field.kind {
	case .Opcode:
		return fmt.tprintf("%s (0x%02x)", opcode_name(value), value)
	case .Rd, .Rs1, .Rs2:
		return fmt.tprintf("%s (x%d)", m.REGISTER_NAMES[value], value)
	case .Csr:
		if name := m.csr_name(value); name != "" {
			return name
		}
		return "no such CSR"
	case .Funct, .Immediate, .Unknown:
	}
	return value_text(value)
}

// The first line under the fields: the type, the instruction, and the
// fields that picked it. The opcode only names a group (SYSTEM holds
// ecall, iret, wfi and the six CSR instructions); funct3, and for OP
// funct7, pick the instruction within it; ecall, ebreak, iret and wfi
// share opcode and funct3, and funct12 tells them apart.
encoding_name_line :: proc(pc: u32, inst: u32, encoding: Encoding) -> string {
	buffer: [64]u8
	builder := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&builder, "%s: %s   (opcode %s", encoding.format, m.disassemble(buffer[:], pc, inst), opcode_name(m.opcode(inst)))
	for index in 0 ..< encoding.field_count {
		field := encoding.fields[index]
		if field.kind == .Funct {
			fmt.sbprintf(&builder, " + %s %s", field.label, field_bits_text(inst, field))
		}
	}
	strings.write_string(&builder, ")")
	return strings.to_string(builder)
}

// The second line: what the immediate (or the CSR field) works out to.
// "" when the type has nothing more to say.
encoding_summary :: proc(pc: u32, inst: u32, encoding: Encoding) -> string {
	switch encoding.format {
	case "I-type":
		return fmt.tprintf("imm = %s (12 bits, sign-extended)", signed_text(i32(m.imm_i(inst))))
	case "I-type (shift)":
		return fmt.tprintf("shift amount = %d (5 bits: 0..31); funct7 0100000 picks srai over srli", (inst >> 20) & 0x1f)
	case "I-type (CSR)":
		return csr_field_text(inst)
	case "I-type (system)":
		return "funct12 picks the instruction: 0x000 ecall, 0x001 ebreak, 0x102 iret (RISC-V's sret), 0x105 wfi (rs1 and rd are 0)"
	case "I-type (fence)":
		return "pred / succ: which accesses (i o r w) must come before / after; here it does nothing (one CPU, no caches)"
	case "S-type":
		return fmt.tprintf(
			"imm = imm[11:5] imm[4:0] = %s %s = %s",
			bits_of(inst, encoding, "imm[11:5]"),
			bits_of(inst, encoding, "imm[4:0]"),
			signed_text(i32(m.imm_s(inst))),
		)
	case "B-type":
		offset := m.imm_b(inst)
		return fmt.tprintf(
			"offset = imm[12] imm[11] imm[10:5] imm[4:1] 0 = %s %s %s %s 0 = %s (bit 0 is always 0, so not stored) -> target %08x",
			bits_of(inst, encoding, "imm[12]"),
			bits_of(inst, encoding, "imm[11]"),
			bits_of(inst, encoding, "imm[10:5]"),
			bits_of(inst, encoding, "imm[4:1]"),
			signed_text(i32(offset)),
			pc + offset,
		)
	case "U-type":
		return fmt.tprintf("imm = 0x%x << 12 = 0x%x", inst >> 12, m.imm_u(inst))
	case "J-type":
		offset := m.imm_j(inst)
		return fmt.tprintf(
			"offset = imm[20] imm[19:12] imm[11] imm[10:1] 0 = %s %s %s %s 0 = %s (bit 0 is always 0, so not stored) -> target %08x",
			bits_of(inst, encoding, "imm[20]"),
			bits_of(inst, encoding, "imm[19:12]"),
			bits_of(inst, encoding, "imm[11]"),
			bits_of(inst, encoding, "imm[10:1]"),
			signed_text(i32(offset)),
			pc + offset,
		)
	}
	return ""
}

// The bits of the field labelled `label`, as a binary string: the
// pieces of a scattered immediate, put back in order by the summary.
@(private = "file")
bits_of :: proc(inst: u32, encoding: Encoding, label: string) -> string {
	for index in 0 ..< encoding.field_count {
		field := encoding.fields[index]
		if field.label == label {
			return field_bits_text(inst, field)
		}
	}
	return "?"
}

// A CSR instruction's csr field read as the CSR's number: its name, and
// RISC-V's two rules in its top bits (TinyLab keeps them):
//   csr = 0xc01 (time): bits 11..10 = 11 read-only, bits 9..8 = 00 user mode too
// For the i forms, also the 5-bit constant in the rs1 field.
@(private = "file")
csr_field_text :: proc(inst: u32) -> string {
	LEVELS := [4]string{"user mode too", "kernel mode only", "(RISC-V's hypervisor)", "(RISC-V's machine mode)"}
	number := inst >> 20
	name := m.csr_name(number)
	access := (number >> 10) & 0b11
	level := (number >> 8) & 0b11
	text := fmt.tprintf(
		"csr = 0x%03x (%s): bits 11..10 = %02b %s, bits 9..8 = %02b %s",
		number,
		name if name != "" else "no such CSR",
		access,
		"read-only" if access == 0b11 else "read/write",
		level,
		LEVELS[level],
	)
	if m.funct3(inst) & 0b100 != 0 {
		text = fmt.tprintf("%s; uimm = %d (a constant, not a register)", text, (inst >> 15) & 0x1f)
	}
	return text
}

// A number: in hex, and in decimal too when that differs: 0x2a (42).
value_text :: proc(value: u32) -> string {
	if value < 10 {
		return fmt.tprintf("%d", value)
	}
	return fmt.tprintf("0x%x (%d)", value, value)
}

// A signed amount (an immediate, an offset) with its sign in front:
// -0x14 (-20).
signed_text :: proc(value: i32) -> string {
	magnitude := u32(value) if value >= 0 else u32(0) - u32(value)
	sign := "-" if value < 0 else ""
	if magnitude < 10 {
		return fmt.tprintf("%d", value)
	}
	return fmt.tprintf("%s0x%x (%d)", sign, magnitude, value)
}

// ------------------------------------------------------------- builders

@(private = "file")
add_field :: proc(encoding: ^Encoding, high: u32, low: u32, label: string, kind: Field_Kind) {
	encoding.fields[encoding.field_count] = Encoding_Field{high, low, label, kind}
	encoding.field_count += 1
}

// rs2 [24:20], rs1 [19:15], funct3 [14:12]: the same place in R / S / B.
@(private = "file")
add_source_registers :: proc(encoding: ^Encoding) {
	add_field(encoding, 24, 20, "rs2", .Rs2)
	add_field(encoding, 19, 15, "rs1", .Rs1)
	add_field(encoding, 14, 12, "funct3", .Funct)
}

// rs1, funct3, rd, opcode: the low 20 bits of every I-type.
@(private = "file")
add_i_type_low :: proc(encoding: ^Encoding, rs1_label := "rs1", rs1_kind := Field_Kind.Rs1) {
	add_field(encoding, 19, 15, rs1_label, rs1_kind)
	add_field(encoding, 14, 12, "funct3", .Funct)
	add_field(encoding, 11, 7, "rd", .Rd)
	add_field(encoding, 6, 0, "opcode", .Opcode)
}

@(private = "file")
r_type :: proc(encoding: ^Encoding) {
	encoding.format = "R-type"
	add_field(encoding, 31, 25, "funct7", .Funct)
	add_source_registers(encoding)
	add_field(encoding, 11, 7, "rd", .Rd)
	add_field(encoding, 6, 0, "opcode", .Opcode)
}

@(private = "file")
i_type :: proc(encoding: ^Encoding) {
	encoding.format = "I-type"
	add_field(encoding, 31, 20, "imm[11:0]", .Immediate)
	add_i_type_low(encoding)
}

// slli, srli, srai: I-type whose immediate is really funct7 (which shift)
// and a 5-bit shift amount.
@(private = "file")
shift_type :: proc(encoding: ^Encoding) {
	encoding.format = "I-type (shift)"
	add_field(encoding, 31, 25, "funct7", .Funct)
	add_field(encoding, 24, 20, "shamt", .Immediate)
	add_i_type_low(encoding)
}

// fence: I-type whose immediate is fm, pred and succ (which accesses it
// orders).
@(private = "file")
fence_type :: proc(encoding: ^Encoding) {
	encoding.format = "I-type (fence)"
	add_field(encoding, 31, 28, "fm", .Immediate)
	add_field(encoding, 27, 24, "pred", .Immediate)
	add_field(encoding, 23, 20, "succ", .Immediate)
	add_i_type_low(encoding)
}

// ecall, ebreak, iret, wfi: I-type whose 12 top bits are not an immediate
// but a code (funct12) saying which of them it is; rs1 and rd are 0.
@(private = "file")
system_type :: proc(encoding: ^Encoding) {
	encoding.format = "I-type (system)"
	add_field(encoding, 31, 20, "funct12", .Funct)
	add_i_type_low(encoding)
}

// The CSR instructions: I-type whose immediate is the CSR's number; the
// immediate forms (csrrwi, ...) use the rs1 field as a 5-bit value.
@(private = "file")
csr_type :: proc(encoding: ^Encoding, immediate_form: bool) {
	encoding.format = "I-type (CSR)"
	add_field(encoding, 31, 20, "csr", .Csr)
	if immediate_form {
		add_i_type_low(encoding, "uimm", .Immediate)
	} else {
		add_i_type_low(encoding)
	}
}

opcode_name :: proc(opcode: u32) -> string {
	switch opcode {
	case m.LOAD: return "LOAD"
	case m.MISC_MEM: return "MISC-MEM"
	case m.OP_IMM: return "OP-IMM"
	case m.AUIPC: return "AUIPC"
	case m.STORE: return "STORE"
	case m.OP: return "OP"
	case m.LUI: return "LUI"
	case m.BRANCH: return "BRANCH"
	case m.JALR: return "JALR"
	case m.JAL: return "JAL"
	case m.SYSTEM: return "SYSTEM"
	}
	return "?"
}
