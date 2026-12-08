package machine

// The CSRs (control and status registers, docs/machine.md: Control
// registers): six, with RISC-V's names and numbers for the supervisor's
// registers, read and written with RISC-V's CSR instructions (Zicsr).
// Their contents are simpler than RISC-V's (no machine mode; the trap's
// pc, mode and SIE go into the trap frame instead of sepc and sstatus).
//
// So far they only hold values; what they mean comes with traps (T3b..),
// interrupts (T4) and paging (T5).

CSR_SSTATUS :: 0x100 // bit 1: SIE, interrupts on; bit 18: SUM
CSR_STVEC :: 0x105 // where every trap jumps
CSR_SSCRATCH :: 0x140 // the kernel stack a trap from user mode switches to
CSR_SCAUSE :: 0x142 // why the last trap happened
CSR_STVAL :: 0x143 // the last trap's detail (an address, an instruction)
CSR_SATP :: 0x180 // paging: MODE (bit 31) and the top table's page number

// sstatus's bits, where RISC-V has them; the others read 0.
SSTATUS_SIE :: u32(1 << 1) // interrupts on
SSTATUS_SUM :: u32(1 << 18) // kernel mode may use user pages

// satp's fields (Sv32): bits 30..22, RISC-V's ASID, read 0 here.
SATP_MODE :: u32(1 << 31) // 1: paging on (Sv32)
SATP_PPN :: u32(0x003f_ffff) // the top-level table's physical page number

Csrs :: struct {
	sstatus:  u32,
	stvec:    u32,
	sscratch: u32,
	scause:   u32,
	stval:    u32,
	satp:     u32,
}

csrs: Csrs

// CSR `number`'s value; ok is false if there is no such CSR.
csr_read :: proc(number: u32) -> (value: u32, ok: bool) {
	switch number {
	case CSR_SSTATUS:
		return csrs.sstatus, true
	case CSR_STVEC:
		return csrs.stvec, true
	case CSR_SSCRATCH:
		return csrs.sscratch, true
	case CSR_SCAUSE:
		return csrs.scause, true
	case CSR_STVAL:
		return csrs.stval, true
	case CSR_SATP:
		return csrs.satp, true
	}
	return 0, false
}

// Writes CSR `number` (which csr_read has found).
csr_write :: proc(number: u32, value: u32) {
	switch number {
	case CSR_SSTATUS:
		csrs.sstatus = value & (SSTATUS_SIE | SSTATUS_SUM)
	case CSR_STVEC:
		csrs.stvec = value & ~u32(3) // bits 1..0 read 0 (RISC-V's MODE: direct only)
	case CSR_SSCRATCH:
		csrs.sscratch = value
	case CSR_SCAUSE:
		csrs.scause = value
	case CSR_STVAL:
		csrs.stval = value
	case CSR_SATP:
		csrs.satp = value & (SATP_MODE | SATP_PPN) // (paging: T5)
	}
}

// The CSR instructions (SYSTEM, funct3 != 0): the CSR number is the
// I-type immediate's 12 bits, unsigned. Each reads the old value into rd
// and writes a new one, in one step:
//
//   csrrw  rd, csr, rs1    csr = rs1
//   csrrs  rd, csr, rs1    csr = csr | rs1     (sets the bits that are 1 in rs1)
//   csrrc  rd, csr, rs1    csr = csr & ~rs1    (clears them)
//   csrrwi / csrrsi / csrrci: the same with rs1's field as a constant, 0..31
//
// csrrs and csrrc with nothing to set or clear (rs1 = x0, or 0) only read:
// that is `csrr rd, csr`. In user mode all of them are illegal: the CSRs
// are the kernel's.
exec_csr :: proc(inst: u32) -> Stop {
	if cpu.mode != .Kernel {
		return .Illegal
	}
	number := inst >> 20
	old, ok := csr_read(number)
	if !ok {
		return .Illegal
	}
	f3 := funct3(inst)
	// The operand: rs1's value, or (the "i" forms, funct3 bit 2) the 5-bit
	// field itself as a number.
	operand := rs1(inst) if f3 & 0b100 != 0 else cpu.x[rs1(inst)]
	switch f3 & 0b011 {
	case 0b01: // csrrw, csrrwi
		csr_write(number, operand)
	case 0b10: // csrrs, csrrsi
		if rs1(inst) != 0 {
			csr_write(number, old | operand)
		}
	case 0b11: // csrrc, csrrci
		if rs1(inst) != 0 {
			csr_write(number, old & ~operand)
		}
	case:
		return .Illegal // funct3 100 is not a CSR instruction
	}
	reg_write(rd(inst), old)
	return .None
}
