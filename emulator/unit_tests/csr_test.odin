package rv_unit_tests

import "core:testing"
import rv "../core"

// Unit tests for the CSR rules in core/csr.odin. Run with `make unit`
// (part of `make test`).
//
// These call csr_read / csr_write directly on a bare Cpu: no machine, no
// instruction, no privilege check. They test what each CSR keeps and
// returns (its WARL rule). zicsr_test.odin tests the instructions, and
// who may use them. csr_write returns false for a CSR that doesn't exist
// or is read-only (the instruction turns that into Illegal_Instruction).

@(test)
read_only_machine_info_is_zero :: proc(t: ^testing.T) {
	// The ID CSRs (0xf11..0xf14): bits 11..10 = 11, read-only. 0 means
	// "not a commercial chip", and hart 0 is the only hart.
	cpu: rv.Cpu
	for address in ([]u32{rv.CSR_MVENDORID, rv.CSR_MARCHID, rv.CSR_MIMPID, rv.CSR_MHARTID}) {
		value, ok := rv.csr_read(&cpu, address)
		testing.expect(t, ok)
		testing.expect_value(t, value, 0)
		testing.expect(t, !rv.csr_write(&cpu, address, 1), "read-only CSR accepted a write")
	}
}

@(test)
unknown_csr_is_rejected :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	_, ok := rv.csr_read(&cpu, 0x7C0) // a custom CSR this emulator doesn't have
	testing.expect(t, !ok)
	testing.expect(t, !rv.csr_write(&cpu, 0x7C0, 1))
}

@(test)
misa_reports_rv64i_and_ignores_writes :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	// misa is writable (the write is accepted), but this hart can't turn
	// extensions off, so writing 0 changes nothing.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MISA, 0))
	value, _ := rv.csr_read(&cpu, rv.CSR_MISA)
	// One bit per extension letter: bit ('X' - 'A').
	testing.expect_value(t, value >> 62, 2) // MXL = 64-bit
	testing.expect_value(t, value & (1 << 8), 1 << 8) // I
	testing.expect_value(t, value & (1 << 18), 1 << 18) // S: supervisor mode
	testing.expect_value(t, value & (1 << 20), 1 << 20) // U: user mode
}

@(test)
mstatus_keeps_only_implemented_fields :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	// Write all ones: only the fields this hart has stick (MIE, MPIE,
	// MPP = 11, MPRV, TVM, TSR, and the supervisor ones SIE, SPIE, SPP,
	// SUM, MXR), plus UXL and SXL, which always read 2 (64-bit); every
	// other bit reads 0.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MSTATUS, ~u64(0)))
	value, _ := rv.csr_read(&cpu, rv.CSR_MSTATUS)
	testing.expect_value(t, value, rv.MSTATUS_MIE | rv.MSTATUS_MPIE | rv.MSTATUS_MPP | rv.MSTATUS_MPRV | rv.MSTATUS_TVM | rv.MSTATUS_TSR | rv.SSTATUS_MASK | rv.MSTATUS_XL_64)
	// sstatus shows SUM and MXR (the kernel's own switches), not MPRV,
	// TVM or TSR: those are machine mode's settings.
	sstatus, _ := rv.csr_read(&cpu, rv.CSR_SSTATUS)
	testing.expect_value(t, sstatus & (rv.MSTATUS_SUM | rv.MSTATUS_MXR), rv.MSTATUS_SUM | rv.MSTATUS_MXR)
	testing.expect_value(t, sstatus & (rv.MSTATUS_MPRV | rv.MSTATUS_TVM | rv.MSTATUS_TSR), 0)

	// Write 0: UXL and SXL can't be written either way, so they stay 2.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MSTATUS, 0))
	value, _ = rv.csr_read(&cpu, rv.CSR_MSTATUS)
	testing.expect_value(t, value, rv.MSTATUS_XL_64)
	testing.expect_value(t, (value & rv.MSTATUS_UXL) >> 32, 2) // user mode: 64-bit
	testing.expect_value(t, (value & rv.MSTATUS_SXL) >> 34, 2) // supervisor mode: 64-bit
}

@(test)
mtvec_and_mepc_alignment :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	// mtvec's low 2 bits are MODE; 2 and 3 are reserved, so bit 1 is
	// forced to 0: only direct (0) or vectored (1) can be stored.
	rv.csr_write(&cpu, rv.CSR_MTVEC, 0x8000_0103) // mode 3 is reserved
	mtvec, _ := rv.csr_read(&cpu, rv.CSR_MTVEC)
	testing.expect_value(t, mtvec, 0x8000_0101) // mode bit 1 cleared

	// mepc holds an instruction address, and with the C extension
	// instructions are 2-byte aligned, so only bit 0 is cleared: 0x...06
	// can be a compressed instruction's address.
	rv.csr_write(&cpu, rv.CSR_MEPC, 0x8000_0007)
	mepc, _ := rv.csr_read(&cpu, rv.CSR_MEPC)
	testing.expect_value(t, mepc, 0x8000_0006)
}

@(test)
plain_csrs_hold_any_value :: proc(t: ^testing.T) {
	// These keep every bit written: no fields, no rules.
	cpu: rv.Cpu
	for address in ([]u32{rv.CSR_MSCRATCH, rv.CSR_MCAUSE, rv.CSR_MTVAL}) {
		testing.expect(t, rv.csr_write(&cpu, address, 0xDEAD_BEEF_1234_5678))
		value, _ := rv.csr_read(&cpu, address)
		testing.expect_value(t, value, 0xDEAD_BEEF_1234_5678)
	}
}

@(test)
counters_read_their_own_count :: proc(t: ^testing.T) {
	// instret and cycle (0xc02, 0xc00) are the read-only user names of
	// minstret and mcycle: the same counters, not copies.
	cpu: rv.Cpu
	cpu.csr.minstret = 42
	cpu.csr.mcycle = 40
	instret, _ := rv.csr_read(&cpu, rv.CSR_INSTRET)
	cycle, _ := rv.csr_read(&cpu, rv.CSR_CYCLE)
	testing.expect_value(t, instret, 42)
	testing.expect_value(t, cycle, 40)
	testing.expect(t, !rv.csr_write(&cpu, rv.CSR_INSTRET, 0), "instret is read-only")
	testing.expect(t, !rv.csr_write(&cpu, rv.CSR_CYCLE, 0), "cycle is read-only")
}

@(test)
writing_one_counter_leaves_the_other :: proc(t: ^testing.T) {
	// The two counters are separate: a write changes only the one named.
	cpu: rv.Cpu
	cpu.csr.minstret = 42
	cpu.csr.mcycle = 42
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MINSTRET, 7))
	testing.expect_value(t, cpu.csr.minstret, 7)
	testing.expect_value(t, cpu.csr.mcycle, 42)
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MCYCLE, 9))
	testing.expect_value(t, cpu.csr.mcycle, 9)
	testing.expect_value(t, cpu.csr.minstret, 7)
}

@(test)
mip_machine_bits_ignore_writes_supervisor_bits_take_them :: proc(t: ^testing.T) {
	// mip has two kinds of bit (interrupts.odin): the machine ones are
	// wires from the devices, the supervisor ones belong to software.
	cpu: rv.Cpu
	cpu.csr.mip = rv.MIP_MTIP // as if the CLINT's alarm were ringing

	// Write all ones: the three supervisor bits (1, 5, 9) turn on; the
	// machine bits stay as the devices drive them (MSIP and MEIP stay 0).
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MIP, ~u64(0)))
	value, _ := rv.csr_read(&cpu, rv.CSR_MIP)
	testing.expect_value(t, value, rv.MIP_MTIP | rv.SUPERVISOR_INTERRUPT_BITS)

	// Write zero: the supervisor bits clear, and MTIP is still pending.
	// Software can't silence a device by writing mip; it has to tell the
	// device (for the timer: a new mtimecmp).
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MIP, 0))
	value, _ = rv.csr_read(&cpu, rv.CSR_MIP)
	testing.expect_value(t, value, rv.MIP_MTIP)
}

@(test)
mie_holds_machine_and_supervisor_enables :: proc(t: ^testing.T) {
	// Write all ones: the six enable bits that exist stick, 11 9 7 5 3 1,
	// every other bit from 1 to 11: 0b1010_1010_1010.
	cpu: rv.Cpu
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MIE, ~u64(0)))
	value, _ := rv.csr_read(&cpu, rv.CSR_MIE)
	testing.expect_value(t, value, 0xaaa)
	testing.expect_value(t, value, rv.INTERRUPT_BITS)
}

@(test)
mstatus_mpp_holds_the_three_modes :: proc(t: ^testing.T) {
	// MPP (bits 12:11) holds the modes the hart has: user (0), supervisor
	// (1) and machine (3). The reserved 2 leaves it as it was.
	// csr_write / csr_read directly: no instruction, so no privilege
	// check, only csr_write's WARL rule. Each expect(csr_write(...))
	// checks the write was accepted (mstatus exists and is writable).
	cpu: rv.Cpu
	cpu.csr.mstatus = rv.MSTATUS_RESET // MPP = 11, machine

	// 00, user: a mode the hart has, so it is kept.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MSTATUS, 0))
	value, _ := rv.csr_read(&cpu, rv.CSR_MSTATUS)
	testing.expect_value(t, value, rv.MSTATUS_XL_64) // user (UXL, SXL: always 2)

	// 01, supervisor: kept too, now that supervisor mode exists.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MSTATUS, rv.mstatus_with_mpp(0, .Supervisor)))
	value, _ = rv.csr_read(&cpu, rv.CSR_MSTATUS)
	testing.expect_value(t, rv.mstatus_mpp(value), rv.Privilege.Supervisor)

	// 10, reserved: not a mode, so MPP keeps its old value. The old
	// value is supervisor, not the reset value, so reading supervisor
	// back proves the write was ignored rather than turned into 0.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MSTATUS, u64(0b10) << 11))
	value, _ = rv.csr_read(&cpu, rv.CSR_MSTATUS)
	testing.expect_value(t, rv.mstatus_mpp(value), rv.Privilege.Supervisor) // unchanged

	// 11, machine: kept. Only MPP was set, so the whole value must be
	// exactly 0x1800, plus the read-only UXL and SXL: the reset value.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MSTATUS, rv.MSTATUS_MPP))
	value, _ = rv.csr_read(&cpu, rv.CSR_MSTATUS)
	testing.expect_value(t, value, rv.MSTATUS_MPP | rv.MSTATUS_XL_64) // machine
	testing.expect_value(t, value, rv.MSTATUS_RESET)
}

@(test)
supervisor_trap_csrs_follow_the_machine_rules :: proc(t: ^testing.T) {
	// Supervisor mode's trap CSRs copy the machine ones' rules.
	cpu: rv.Cpu

	// stvec, like mtvec: MODE 3 is reserved, so bit 1 is cleared.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_STVEC, 0x8000_0103))
	stvec, _ := rv.csr_read(&cpu, rv.CSR_STVEC)
	testing.expect_value(t, stvec, 0x8000_0101)

	// sepc, like mepc: instructions are 2-byte aligned, bit 0 cleared.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SEPC, 0x8000_0007))
	sepc, _ := rv.csr_read(&cpu, rv.CSR_SEPC)
	testing.expect_value(t, sepc, 0x8000_0006)

	// sscratch, scause, stval keep every bit.
	for address in ([]u32{rv.CSR_SSCRATCH, rv.CSR_SCAUSE, rv.CSR_STVAL}) {
		testing.expect(t, rv.csr_write(&cpu, address, 0xDEAD_BEEF_1234_5678))
		value, _ := rv.csr_read(&cpu, address)
		testing.expect_value(t, value, 0xDEAD_BEEF_1234_5678)
	}

	// Each one's own field, not the machine twin's: mscratch stays 0.
	testing.expect_value(t, cpu.csr.mscratch, 0)

	// All five are supervisor level: bits 9..8 of the number = 01.
	for address in ([]u32{rv.CSR_STVEC, rv.CSR_SSCRATCH, rv.CSR_SEPC, rv.CSR_SCAUSE, rv.CSR_STVAL}) {
		testing.expect_value(t, rv.csr_level(address), 1)
	}
}

@(test)
sstatus_is_a_view_of_mstatus :: proc(t: ^testing.T) {
	// sstatus is mstatus through SSTATUS_MASK (SIE, SPIE, SPP): no
	// storage of its own. A read also shows UXL (user mode's width,
	// read-only: 2, 64-bit).
	cpu: rv.Cpu
	cpu.csr.mstatus = rv.MSTATUS_RESET | rv.MSTATUS_MIE // MPP = machine, MIE on
	machine_fields := cpu.csr.mstatus

	// Write all ones to sstatus: only the supervisor fields turn on.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SSTATUS, ~u64(0)))
	sstatus, _ := rv.csr_read(&cpu, rv.CSR_SSTATUS)
	testing.expect_value(t, sstatus, rv.SSTATUS_MASK | u64(2) << 32)
	// They are mstatus's bits, and the machine fields are untouched.
	testing.expect_value(t, cpu.csr.mstatus, machine_fields | rv.SSTATUS_MASK)

	// Write 0 to sstatus: the supervisor fields go off, MIE and MPP stay.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SSTATUS, 0))
	testing.expect_value(t, cpu.csr.mstatus, machine_fields)

	// The other way round: a write to mstatus shows through sstatus.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MSTATUS, machine_fields | rv.MSTATUS_SPP))
	sstatus, _ = rv.csr_read(&cpu, rv.CSR_SSTATUS)
	testing.expect_value(t, sstatus, rv.MSTATUS_SPP | u64(2) << 32)

	// sstatus is supervisor level (0x100: bits 9..8 = 01).
	testing.expect_value(t, rv.csr_level(rv.CSR_SSTATUS), 1)
}

@(test)
medeleg_holds_only_delegable_causes :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	// Write all ones: only causes 0..9 and the page faults (12, 13, 15)
	// stick: the exceptions this hart can raise below machine mode. Bit
	// 11, ecall from machine mode, can never be delegated: a trap never
	// goes down a level. 10 and 14 are reserved.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MEDELEG, ~u64(0)))
	value, _ := rv.csr_read(&cpu, rv.CSR_MEDELEG)
	testing.expect_value(t, value, rv.MEDELEG_WRITABLE)
	testing.expect_value(t, value, 0xb3ff)
	testing.expect_value(t, value & (1 << 11), 0)

	// A typical kernel setup: user ecalls and illegal instructions go to
	// the kernel in supervisor mode.
	wanted := u64(1) << u64(rv.Trap_Cause.Ecall_From_U_Mode) | u64(1) << u64(rv.Trap_Cause.Illegal_Instruction)
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MEDELEG, wanted))
	value, _ = rv.csr_read(&cpu, rv.CSR_MEDELEG)
	testing.expect_value(t, value, wanted)

	// medeleg is machine level (0x302: bits 9..8 = 11): only machine mode
	// decides what supervisor mode gets.
	testing.expect_value(t, rv.csr_level(rv.CSR_MEDELEG), 3)
}

@(test)
mideleg_holds_only_supervisor_interrupts :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	// Write all ones: only bits 1, 5 and 9 stick, the supervisor
	// interrupts. Machine interrupts (3, 7, 11) can't be delegated: they
	// always go to machine mode, so their bits read 0.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MIDELEG, ~u64(0)))
	value, _ := rv.csr_read(&cpu, rv.CSR_MIDELEG)
	testing.expect_value(t, value, rv.SUPERVISOR_INTERRUPT_BITS)

	// Asking for the supervisor and the machine timer: only the
	// supervisor one is kept.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MIDELEG, rv.MIP_STIP | rv.MIP_MTIP))
	value, _ = rv.csr_read(&cpu, rv.CSR_MIDELEG)
	testing.expect_value(t, value, rv.MIP_STIP)

	// mideleg is machine level (0x303: bits 9..8 = 11), like medeleg.
	testing.expect_value(t, rv.csr_level(rv.CSR_MIDELEG), 3)
}

@(test)
sie_is_mie_through_mideleg :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	rv.csr_write(&cpu, rv.CSR_MIE, ~u64(0)) // all six enables on: 0xaaa
	rv.csr_write(&cpu, rv.CSR_MIDELEG, rv.MIP_STIP) // only the supervisor timer delegated

	// sie shows only the delegated bit: supervisor mode can't see that
	// machine mode turned its own interrupts on.
	value, _ := rv.csr_read(&cpu, rv.CSR_SIE)
	testing.expect_value(t, value, rv.MIP_STIP) // 0x020

	// Writing 0 clears only STIE: the bits that aren't delegated (all
	// the machine ones, SSIE, SEIE) stay as they were in mie.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SIE, 0))
	testing.expect_value(t, cpu.csr.mie, rv.INTERRUPT_BITS &~ rv.MIP_STIP) // 0xa8a
	// Writing all ones turns only STIE back on.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SIE, ~u64(0)))
	testing.expect_value(t, cpu.csr.mie, rv.INTERRUPT_BITS)

	// Nothing delegated: sie reads 0 and writes change nothing.
	rv.csr_write(&cpu, rv.CSR_MIDELEG, 0)
	value, _ = rv.csr_read(&cpu, rv.CSR_SIE)
	testing.expect_value(t, value, 0)
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SIE, 0))
	testing.expect_value(t, cpu.csr.mie, rv.INTERRUPT_BITS)

	// sie is supervisor level (0x104: bits 9..8 = 01).
	testing.expect_value(t, rv.csr_level(rv.CSR_SIE), 1)
}

@(test)
sip_is_mip_through_mideleg_and_only_ssip_is_writable :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	cpu.csr.mip = rv.MIP_MTIP | rv.MIP_STIP // the CLINT's alarm, and a forwarded tick
	rv.csr_write(&cpu, rv.CSR_MIDELEG, ~u64(0)) // all three supervisor interrupts: 0x222

	// sip hides the machine timer: only STIP shows.
	value, _ := rv.csr_read(&cpu, rv.CSR_SIP)
	testing.expect_value(t, value, rv.MIP_STIP)

	// Writing all ones sets only SSIP. STIP was already 1; SEIP stays 0:
	// supervisor mode can't raise or clear those through sip.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SIP, ~u64(0)))
	testing.expect_value(t, cpu.csr.mip, rv.MIP_MTIP | rv.MIP_STIP | rv.MIP_SSIP)
	// Writing 0 clears only SSIP: STIP is still pending.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SIP, 0))
	testing.expect_value(t, cpu.csr.mip, rv.MIP_MTIP | rv.MIP_STIP)

	// SSIP not delegated: it isn't supervisor mode's to set.
	rv.csr_write(&cpu, rv.CSR_MIDELEG, rv.MIP_STIP)
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SIP, ~u64(0)))
	testing.expect_value(t, cpu.csr.mip, rv.MIP_MTIP | rv.MIP_STIP)

	// sip is supervisor level (0x144: bits 9..8 = 01).
	testing.expect_value(t, rv.csr_level(rv.CSR_SIP), 1)
}

@(test)
time_needs_a_clock_and_is_read_only :: proc(t: ^testing.T) {
	// A bare Cpu has no clock attached (Cpu.time_source is set by the
	// CLINT): reading time fails, as for a CSR that doesn't exist, so
	// csrr time would be an illegal instruction.
	cpu: rv.Cpu
	_, ok := rv.csr_read(&cpu, rv.CSR_TIME)
	testing.expect(t, !ok)

	// 0xc01: bits 11..10 = 11 (read-only), bits 9..8 = 00 (any mode may
	// read it). A write is refused, clock or not.
	testing.expect(t, rv.csr_is_read_only(rv.CSR_TIME))
	testing.expect_value(t, rv.csr_level(rv.CSR_TIME), 0)
	testing.expect(t, !rv.csr_write(&cpu, rv.CSR_TIME, 5))
}

@(test)
counteren_hold_only_the_three_counters :: proc(t: ^testing.T) {
	// Write all ones: bits 0..2 stick (cycle, time, instret); the others
	// would be for performance counters this hart doesn't have.
	cpu: rv.Cpu
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MCOUNTEREN, ~u64(0)))
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SCOUNTEREN, ~u64(0)))
	value, _ := rv.csr_read(&cpu, rv.CSR_MCOUNTEREN)
	testing.expect_value(t, value, 0b111)
	value, _ = rv.csr_read(&cpu, rv.CSR_SCOUNTEREN)
	testing.expect_value(t, value, 0b111)
	// mcounteren is machine level (0x306), scounteren supervisor (0x106):
	// each is set by the mode that hands the permission down.
	testing.expect_value(t, rv.csr_level(rv.CSR_MCOUNTEREN), 3)
	testing.expect_value(t, rv.csr_level(rv.CSR_SCOUNTEREN), 1)
}

@(test)
counter_allowed_follows_both_registers :: proc(t: ^testing.T) {
	// cycle (bit 0) from each mode, for each combination of the two bits.
	Case :: struct {
		mode:       rv.Privilege,
		mcounteren: u64,
		scounteren: u64,
		allowed:    bool,
	}
	cases := [?]Case {
		{.Machine, 0, 0, true}, // machine mode: always
		{.Supervisor, 0, 0, false}, // supervisor: needs mcounteren
		{.Supervisor, 0, 1, false}, //   scounteren doesn't count for it
		{.Supervisor, 1, 0, true},
		{.User, 1, 0, false}, // user: needs both
		{.User, 0, 1, false}, //   scounteren can't pass on what S wasn't given
		{.User, 1, 1, true},
	}
	for c in cases {
		cpu: rv.Cpu
		cpu.privilege = c.mode
		cpu.csr.mcounteren = c.mcounteren
		cpu.csr.scounteren = c.scounteren
		testing.expectf(t, rv.counter_allowed(&cpu, rv.CSR_CYCLE) == c.allowed, "%v", c)
	}

	// Each counter has its own bit: with only TM (time) allowed for user
	// mode, cycle and instret are still refused.
	cpu: rv.Cpu
	cpu.privilege = .User
	cpu.csr.mcounteren = rv.COUNTEREN_TM
	cpu.csr.scounteren = rv.COUNTEREN_TM
	testing.expect(t, rv.counter_allowed(&cpu, rv.CSR_TIME))
	testing.expect(t, !rv.counter_allowed(&cpu, rv.CSR_CYCLE))
	testing.expect(t, !rv.counter_allowed(&cpu, rv.CSR_INSTRET))
	// Other CSRs aren't counters: no bit needed (their level still is).
	testing.expect(t, rv.counter_allowed(&cpu, rv.CSR_SSCRATCH))
}

@(test)
menvcfg_keeps_only_stce :: proc(t: ^testing.T) {
	// Write all ones: only bit 63, STCE (Sstc on), sticks. The other
	// fields belong to extensions this hart doesn't have.
	cpu: rv.Cpu
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_MENVCFG, ~u64(0)))
	value, _ := rv.csr_read(&cpu, rv.CSR_MENVCFG)
	testing.expect_value(t, value, rv.MENVCFG_STCE)
	testing.expect_value(t, value, u64(1) << 63)
	// Machine level (0x30a): only machine mode turns Sstc on.
	testing.expect_value(t, rv.csr_level(rv.CSR_MENVCFG), 3)
}

@(test)
stimecmp_needs_stce_and_tm_below_machine_mode :: proc(t: ^testing.T) {
	Case :: struct {
		mode:       rv.Privilege,
		menvcfg:    u64,
		mcounteren: u64,
		allowed:    bool,
	}
	stce, tm := rv.MENVCFG_STCE, rv.COUNTEREN_TM
	cases := [?]Case {
		{.Machine, 0, 0, true}, // machine mode: always
		{.Supervisor, 0, 0, false}, // supervisor: Sstc off
		{.Supervisor, stce, 0, false}, //   Sstc on, but time not allowed
		{.Supervisor, 0, tm, false}, //   time allowed, but Sstc off
		{.Supervisor, stce, tm, true}, //   both: the kernel has its timer
		{.User, stce, tm, false}, // user: stimecmp is a supervisor CSR
	}
	for c in cases {
		cpu: rv.Cpu
		cpu.privilege = c.mode
		cpu.csr.menvcfg = c.menvcfg
		cpu.csr.mcounteren = c.mcounteren
		testing.expectf(t, rv.csr_allowed(&cpu, rv.CSR_STIMECMP) == c.allowed, "%v", c)
	}
}

@(test)
stimecmp_starts_with_no_alarm_and_holds_any_value :: proc(t: ^testing.T) {
	machine := rv.machine_create(4096, 0)
	defer rv.machine_destroy(&machine)
	// All ones at reset: the farthest time, so no alarm (like mtimecmp).
	value, _ := rv.csr_read(&machine.cpu, rv.CSR_STIMECMP)
	testing.expect_value(t, value, max(u64))
	// Any 64-bit time can be written.
	testing.expect(t, rv.csr_write(&machine.cpu, rv.CSR_STIMECMP, 0x1234_5678_9abc))
	value, _ = rv.csr_read(&machine.cpu, rv.CSR_STIMECMP)
	testing.expect_value(t, value, 0x1234_5678_9abc)
}

@(test)
satp_holds_bare_and_sv39 :: proc(t: ^testing.T) {
	// satp takes the modes this hart has: 0 (Bare) and 8 (Sv39, bits
	// 63..60), with the root table's page number below.
	cpu: rv.Cpu
	sv39 := u64(8) << 60 | 0x8_0001 // Sv39, root table at physical page 0x80001
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SATP, sv39))
	value, _ := rv.csr_read(&cpu, rv.CSR_SATP)
	testing.expect_value(t, value, sv39)

	// A mode it doesn't have (9, Sv48) is ignored whole: software writes
	// it and reads it back to find out which modes exist.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SATP, u64(9) << 60 | 0x8_0002)) // no trap...
	value, _ = rv.csr_read(&cpu, rv.CSR_SATP)
	testing.expect_value(t, value, sv39) // ...but nothing changed

	// Bare mode is kept as written: paging off.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SATP, 0))
	value, _ = rv.csr_read(&cpu, rv.CSR_SATP)
	testing.expect_value(t, value, 0)

	// Supervisor level (0x180): the kernel manages its page tables.
	testing.expect_value(t, rv.csr_level(rv.CSR_SATP), 1)
}

@(test)
pmp_csrs_follow_their_warl_rules :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	// What xv6's start.c writes: entry 0 covers all of memory with read,
	// write and run. 0xf = A 01 (TOR: from address 0 up to pmpaddr0) and
	// R W X; pmpaddr0 all ones (54 bits) is the top of the address space.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_PMPADDR0, 0x3f_ffff_ffff_ffff))
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_PMPCFG0, 0xf))
	value, _ := rv.csr_read(&cpu, rv.CSR_PMPADDR0)
	testing.expect_value(t, value, 0x3f_ffff_ffff_ffff)
	value, _ = rv.csr_read(&cpu, rv.CSR_PMPCFG0)
	testing.expect_value(t, value, 0xf)

	// pmpaddr holds address bits 55..2: its bits 53..0. All ones keeps 54
	// bits (granularity 4 bytes: every one of them writable).
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_PMPADDR0 + 5, ~u64(0)))
	value, _ = rv.csr_read(&cpu, rv.CSR_PMPADDR0 + 5)
	testing.expect_value(t, value, (u64(1) << 54) - 1)

	// A config byte: bits 6..5 read 0, and W without R (reserved) loses
	// W. 0x62 = bits 6, 5 and W: all three go, for entry 8 (pmpcfg2's
	// lowest byte); 0x07 = R W X for entry 9 stays.
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_PMPCFG2, 0x0762))
	value, _ = rv.csr_read(&cpu, rv.CSR_PMPCFG2)
	testing.expect_value(t, value, 0x0700)

	// RV64 has no odd pmpcfg CSRs: pmpcfg1 doesn't exist.
	_, exists := rv.csr_read(&cpu, rv.CSR_PMPCFG0 + 1)
	testing.expect(t, !exists)
	// Machine level (0x3a0): only machine mode sets up protection.
	testing.expect_value(t, rv.csr_level(rv.CSR_PMPCFG0), 3)
}

@(test)
locked_pmp_entries_ignore_writes :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	// Entry 1: locked (L, bit 7), TOR (A = 01), read only. Written into
	// pmpcfg0's second byte.
	locked_tor := u64(rv.PMP_L | rv.PMP_A_TOR | rv.PMP_R)
	rv.csr_write(&cpu, rv.CSR_PMPADDR0 + 1, 0x2000)
	rv.csr_write(&cpu, rv.CSR_PMPCFG0, locked_tor << 8)

	// Its config byte and address can't change any more (until reset)...
	rv.csr_write(&cpu, rv.CSR_PMPCFG0, 0)
	rv.csr_write(&cpu, rv.CSR_PMPADDR0 + 1, 0x3000)
	value, _ := rv.csr_read(&cpu, rv.CSR_PMPCFG0)
	testing.expect_value(t, value, locked_tor << 8)
	value, _ = rv.csr_read(&cpu, rv.CSR_PMPADDR0 + 1)
	testing.expect_value(t, value, 0x2000)
	// ...nor can entry 0's address: a TOR entry's range starts there.
	rv.csr_write(&cpu, rv.CSR_PMPADDR0, 0x1000)
	value, _ = rv.csr_read(&cpu, rv.CSR_PMPADDR0)
	testing.expect_value(t, value, 0)
	// Entry 0's own config byte isn't locked: it still changes.
	rv.csr_write(&cpu, rv.CSR_PMPCFG0, locked_tor << 8 | 0x7)
	value, _ = rv.csr_read(&cpu, rv.CSR_PMPCFG0)
	testing.expect_value(t, value & 0xff, 0x7)
}

@(test)
spp_helpers_read_and_write_bit_8 :: proc(t: ^testing.T) {
	// SPP is one bit (8): supervisor when set, user when clear.
	status := rv.MSTATUS_RESET // MPP = machine, SPP = 0
	testing.expect_value(t, rv.mstatus_spp(status), rv.Privilege.User)

	status = rv.mstatus_with_spp(status, .Supervisor)
	testing.expect_value(t, status, rv.MSTATUS_RESET | rv.MSTATUS_SPP) // only bit 8 changed
	testing.expect_value(t, rv.mstatus_spp(status), rv.Privilege.Supervisor)

	status = rv.mstatus_with_spp(status, .User)
	testing.expect_value(t, status, rv.MSTATUS_RESET) // and back
}

