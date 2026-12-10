package machine

import "core:fmt"

// The disassembler: instruction bits back to assembly text, for --trace,
// --disasm and the debugger. The text is what `objdump -d -M no-aliases`
// prints (the real instruction, never a pseudo-instruction such as li or
// ret; ABI register names), with one space after the name where objdump
// has a tab, so `make check` can compare the two (tests/compare_disasm.sh).
// The number styles are objdump's too:
//   immediates and offsets: signed decimal        addi a0,zero,-1
//   shift amounts, lui / auipc's field: hex        slli t0,t0,0x1f
//   branch and jump targets: the address, hex      bne t0,t1,8000001c
//   CSRs by name, else their number in hex          csrrs t0,sstatus,zero
//   not an instruction this machine has            .word 0x00000000

// The ABI names of x0..x31, as assemblers and objdump write them.
//   zero: always 0    ra: return address   sp: stack pointer
//   gp / tp: global / thread pointer        t0..t6: temporaries
//   s0..s11: saved (a function keeps them)  a0..a7: arguments, results
REGISTER_NAMES := [32]string {
	"zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
	"s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5",
	"a6", "a7", "s2", "s3", "s4", "s5", "s6", "s7",
	"s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6",
}

// The text is written into `buffer` (64 bytes is always enough); the
// string returned points into it.
disassemble :: proc(buffer: []u8, pc: u32, inst: u32) -> string {
	d := REGISTER_NAMES[rd(inst)]
	s1 := REGISTER_NAMES[rs1(inst)]
	s2 := REGISTER_NAMES[rs2(inst)]
	f3 := funct3(inst)
	f7 := funct7(inst)

	// Each case returns the text, or falls out of the switch for an
	// encoding that doesn't exist (shown as data, at the bottom).
	switch opcode(inst) {
	case LUI:
		return fmt.bprintf(buffer, "lui %s,0x%x", d, inst >> 12)
	case AUIPC:
		return fmt.bprintf(buffer, "auipc %s,0x%x", d, inst >> 12)
	case JAL:
		return fmt.bprintf(buffer, "jal %s,%x", d, pc + imm_j(inst))
	case JALR:
		if f3 == 0 {
			return fmt.bprintf(buffer, "jalr %s,%d(%s)", d, i32(imm_i(inst)), s1)
		}
	case BRANCH:
		names := [8]string{"beq", "bne", "", "", "blt", "bge", "bltu", "bgeu"}
		if names[f3] != "" {
			return fmt.bprintf(buffer, "%s %s,%s,%x", names[f3], s1, s2, pc + imm_b(inst))
		}
	case LOAD:
		names := [8]string{"lb", "lh", "lw", "", "lbu", "lhu", "", ""}
		if names[f3] != "" {
			return fmt.bprintf(buffer, "%s %s,%d(%s)", names[f3], d, i32(imm_i(inst)), s1)
		}
	case STORE:
		names := [8]string{"sb", "sh", "sw", "", "", "", "", ""}
		if names[f3] != "" {
			return fmt.bprintf(buffer, "%s %s,%d(%s)", names[f3], s2, i32(imm_s(inst)), s1)
		}
	case OP_IMM:
		switch f3 {
		case 0b001: // slli: a 5-bit amount, bits 31..25 zero
			if f7 == 0 {
				return fmt.bprintf(buffer, "slli %s,%s,0x%x", d, s1, rs2(inst))
			}
		case 0b101: // srli, srai
			if f7 == 0 || f7 == 0b0100000 {
				return fmt.bprintf(buffer, "%s %s,%s,0x%x", "srai" if f7 != 0 else "srli", d, s1, rs2(inst))
			}
		case:
			names := [8]string{"addi", "", "slti", "sltiu", "xori", "", "ori", "andi"}
			return fmt.bprintf(buffer, "%s %s,%s,%d", names[f3], d, s1, i32(imm_i(inst)))
		}
	case OP:
		name := ""
		switch f7 {
		case 0:
			names := [8]string{"add", "sll", "slt", "sltu", "xor", "srl", "or", "and"}
			name = names[f3]
		case 0b0100000:
			name = "sub" if f3 == 0b000 else "sra" if f3 == 0b101 else ""
		case 0b0000001:
			names := [8]string{"mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"}
			name = names[f3]
		}
		if name != "" {
			return fmt.bprintf(buffer, "%s %s,%s,%s", name, d, s1, s2)
		}
	case MISC_MEM:
		if f3 == 0 {
			return fmt.bprintf(buffer, "fence %s,%s", fence_set(inst >> 24), fence_set(inst >> 20))
		}
	case SYSTEM:
		names := [8]string{"", "csrrw", "csrrs", "csrrc", "", "csrrwi", "csrrsi", "csrrci"}
		if names[f3] != "" {
			csr_buffer: [8]u8
			csr := csr_name(inst >> 20)
			if csr == "" {
				csr = fmt.bprintf(csr_buffer[:], "0x%x", inst >> 20)
			}
			if f3 & 0b100 != 0 { // the immediate forms: rs1's field is the value
				return fmt.bprintf(buffer, "%s %s,%s,%d", names[f3], d, csr, rs1(inst))
			}
			return fmt.bprintf(buffer, "%s %s,%s,%s", names[f3], d, csr, s1)
		}
		if f3 == 0 && f7 == 0b0001001 && rd(inst) == 0 {
			return fmt.bprintf(buffer, "sfence.vma %s,%s", s1, s2)
		}
		switch inst {
		case ECALL:
			return fmt.bprintf(buffer, "ecall")
		case EBREAK:
			return fmt.bprintf(buffer, "ebreak")
		case IRET:
			return fmt.bprintf(buffer, "sret") // iret: sret's encoding
		case WFI:
			return fmt.bprintf(buffer, "wfi")
		}
	}
	return fmt.bprintf(buffer, ".word 0x%08x", inst)
}

// The CSRs' names, as assemblers and objdump spell them; "" for others.
csr_name :: proc(number: u32) -> string {
	switch number {
	case CSR_SSTATUS: return "sstatus"
	case CSR_SIE: return "sie"
	case CSR_STVEC: return "stvec"
	case CSR_SSCRATCH: return "sscratch"
	case CSR_SCAUSE: return "scause"
	case CSR_STVAL: return "stval"
	case CSR_SIP: return "sip"
	case CSR_STIMECMP: return "stimecmp"
	case CSR_STIMECMPH: return "stimecmph"
	case CSR_SATP: return "satp"
	case CSR_TIME: return "time"
	case CSR_TIMEH: return "timeh"
	}
	return ""
}

// A fence's set of accesses, bits 3..0 = device input, device output,
// memory read, memory write: "iorw", "rw", ..., or "0" for none.
@(private = "file")
fence_set :: proc(bits: u32) -> string {
	sets := [16]string {
		"0", "w", "r", "rw", "o", "ow", "or", "orw",
		"i", "iw", "ir", "irw", "io", "iow", "ior", "iorw",
	}
	return sets[bits & 0xf]
}
