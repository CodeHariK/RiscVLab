package rv_unit_tests

import "core:testing"
import rv "../core"

// Unit tests for the C extension (core/rv64c.odin): every compressed
// instruction expands to the 4-byte one it stands for, and a hart runs
// them with the right sizes: pc + 2, links to pc + 2, 2-byte alignment,
// and a 4-byte instruction whose halves are on two pages.

// Each compressed instruction and the 4-byte one it stands for, both
// assembled by GNU as (compressed_vectors.py, from pairs like
// "c.addi a0, 1 | addi a0, a0, 1": the assembler refuses a c. form that
// can't be encoded, so the pairs are checked too).
@(private = "file")
EXPANSIONS := [?]struct {
	compressed: u32,
	full:       u32,
	text:       string,
} {
	{0x0800, 0x01010413, "c.addi4spn s0, sp, 16"},
	{0x1ffc, 0x3fc10793, "c.addi4spn a5, sp, 1020"},
	{0x40c8, 0x0044a503, "c.lw a0, 4(s1)"},
	{0x5f7c, 0x07c72783, "c.lw a5, 124(a4)"},
	{0x6488, 0x0084b503, "c.ld a0, 8(s1)"},
	{0x7f7c, 0x0f873783, "c.ld a5, 248(a4)"},
	{0xc0c8, 0x00a4a223, "c.sw a0, 4(s1)"},
	{0xdf7c, 0x06f72e23, "c.sw a5, 124(a4)"},
	{0xe488, 0x00a4b423, "c.sd a0, 8(s1)"},
	{0xff7c, 0x0ef73c23, "c.sd a5, 248(a4)"},
	{0x0001, 0x00000013, "c.nop"},
	{0x0505, 0x00150513, "c.addi a0, 1"},
	{0x1281, 0xfe028293, "c.addi t0, -32"},
	{0x02fd, 0x01f28293, "c.addi t0, 31"},
	{0x2505, 0x0015051b, "c.addiw a0, 1"},
	{0x35fd, 0xfff5859b, "c.addiw a1, -1"},
	{0x4501, 0x00000513, "c.li a0, 0"},
	{0x5301, 0xfe000313, "c.li t1, -32"},
	{0x437d, 0x01f00313, "c.li t1, 31"},
	{0x7139, 0xfc010113, "c.addi16sp sp, -64"},
	{0x617d, 0x1f010113, "c.addi16sp sp, 496"},
	{0x7101, 0xe0010113, "c.addi16sp sp, -512"},
	{0x6505, 0x00001537, "c.lui a0, 1"},
	{0x74fd, 0xfffff4b7, "c.lui s1, 0xfffff"},
	{0x63fd, 0x0001f3b7, "c.lui t2, 31"},
	{0x7381, 0xfffe03b7, "c.lui t2, 0xfffe0"},
	{0x8105, 0x00155513, "c.srli a0, 1"},
	{0x90fd, 0x03f4d493, "c.srli s1, 63"},
	{0x850d, 0x40355513, "c.srai a0, 3"},
	{0x9781, 0x4207d793, "c.srai a5, 32"},
	{0x997d, 0xfff57513, "c.andi a0, -1"},
	{0x883d, 0x00f47413, "c.andi s0, 15"},
	{0x8d0d, 0x40b50533, "c.sub a0, a1"},
	{0x8c3d, 0x00f44433, "c.xor s0, a5"},
	{0x8e55, 0x00d66633, "c.or a2, a3"},
	{0x8f65, 0x00977733, "c.and a4, s1"},
	{0x9d0d, 0x40b5053b, "c.subw a0, a1"},
	{0x9fb9, 0x00e787bb, "c.addw a5, a4"},
	{0xa081, 0x0400006f, "c.j .+64"},
	{0xb001, 0x801ff06f, "c.j .-2048"},
	{0xaffd, 0x7fe0006f, "c.j .+2046"},
	{0xc901, 0x00050863, "c.beqz a0, .+16"},
	{0xd081, 0xf00480e3, "c.beqz s1, .-256"},
	{0xeffd, 0x0e079f63, "c.bnez a5, .+254"},
	{0x0506, 0x00151513, "c.slli a0, 1"},
	{0x1ffe, 0x03ff9f93, "c.slli t6, 63"},
	{0x4502, 0x00012503, "c.lwsp a0, 0(sp)"},
	{0x50fe, 0x0fc12083, "c.lwsp ra, 252(sp)"},
	{0x6502, 0x00013503, "c.ldsp a0, 0(sp)"},
	{0x70fe, 0x1f813083, "c.ldsp ra, 504(sp)"},
	{0x8502, 0x00050067, "c.jr a0"},
	{0x8082, 0x00008067, "c.jr ra"},
	{0x852e, 0x00b00533, "c.mv a0, a1"},
	{0x9002, 0x00100073, "c.ebreak"},
	{0x9782, 0x000780e7, "c.jalr a5"},
	{0x952e, 0x00b50533, "c.add a0, a1"},
	{0x92fe, 0x01f282b3, "c.add t0, t6"},
	{0xc02a, 0x00a12023, "c.swsp a0, 0(sp)"},
	{0xdf86, 0x0e112e23, "c.swsp ra, 252(sp)"},
	{0xe02a, 0x00a13023, "c.sdsp a0, 0(sp)"},
	{0xff86, 0x1e113c23, "c.sdsp ra, 504(sp)"},
}

@(test)
every_compressed_instruction_expands_to_its_full_form :: proc(t: ^testing.T) {
	for expansion in EXPANSIONS {
		full, ok := rv.expand_compressed(expansion.compressed)
		testing.expectf(t, ok, "%s (0x%04x) should be legal", expansion.text, expansion.compressed)
		testing.expectf(t, full == expansion.full, "%s (0x%04x): expanded to 0x%08x, want 0x%08x", expansion.text, expansion.compressed, full, expansion.full)
	}
}

@(test)
reserved_and_floating_point_encodings_are_illegal :: proc(t: ^testing.T) {
	illegal := [?]u32 {
		0x0000, // all zeros: c.addi4spn with 0, the classic "ran into empty memory"
		0x2000, // c.fld (needs D)
		0xa000, // c.fsd
		0x2002, // c.fldsp
		0xa002, // c.fsdsp
		0x2001, // c.addiw with rd = 0
		0x6101, // c.addi16sp with 0
		0x6501, // c.lui a0 with 0
		0x4002, // c.lwsp with rd = 0
		0x6002, // c.ldsp with rd = 0
		0x8002, // c.jr with rs1 = 0
		0x9c41, // the reserved one after c.subw / c.addw
		0x8000, // quadrant 0, funct3 100: reserved
	}
	for c in illegal {
		_, ok := rv.expand_compressed(c)
		testing.expectf(t, !ok, "0x%04x should be illegal", c)
	}
}

// A machine-mode hart at RAM_BASE with `halves` (2-byte parcels) there,
// and a trap handler.
@(private = "file")
machine_with_halves :: proc(halves: ..u16) -> rv.Machine {
	machine := rv.machine_create(64 * 1024, 16)
	for half, index in halves {
		rv.machine_store(&machine, rv.RAM_BASE + u64(index) * 2, 2, u64(half))
	}
	machine.cpu.csr.mtvec = rv.RAM_BASE + 0x800
	return machine
}

@(test)
a_compressed_instruction_moves_pc_by_2 :: proc(t: ^testing.T) {
	// c.li a0, 5; then addi a0, a0, 1 (4 bytes, at a 2-byte boundary);
	// then c.addi a0, 1.
	machine := machine_with_halves(0x4515, 0x0513, 0x0015, 0x0505)
	defer rv.machine_destroy(&machine)

	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.regs[10], 5)
	testing.expect_value(t, machine.cpu.pc, rv.RAM_BASE + 2) // 2 bytes on
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.regs[10], 6)
	testing.expect_value(t, machine.cpu.pc, rv.RAM_BASE + 6) // 4 bytes on
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.regs[10], 7)
	testing.expect_value(t, machine.cpu.pc, rv.RAM_BASE + 8)
	testing.expect_value(t, machine.cpu.csr.minstret, 3) // each counts as one
}

@(test)
c_jalr_links_to_pc_plus_2 :: proc(t: ^testing.T) {
	// c.jalr a5: jumps to a5 and puts the next instruction's address,
	// pc + 2, in ra.
	machine := machine_with_halves(0x9782)
	defer rv.machine_destroy(&machine)
	machine.cpu.regs[15] = rv.RAM_BASE + 0x102 // a5: only 2-byte aligned, fine with C

	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.pc, rv.RAM_BASE + 0x102)
	testing.expect_value(t, machine.cpu.regs[1], rv.RAM_BASE + 2) // ra
}

@(test)
an_illegal_compressed_instruction_reports_its_2_bytes :: proc(t: ^testing.T) {
	// 0x0000, then something else: mtval gets just the 2 bytes, 0.
	machine := machine_with_halves(0x0000, 0x4515)
	defer rv.machine_destroy(&machine)

	testing.expect(t, rv.machine_step(&machine) == nil) // into the handler
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Illegal_Instruction))
	testing.expect_value(t, machine.cpu.csr.mtval, 0)
	testing.expect_value(t, machine.cpu.csr.mepc, rv.RAM_BASE)
}

@(test)
misa_has_c :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	misa, _ := rv.csr_read(&cpu, rv.CSR_MISA)
	testing.expect_value(t, misa & (1 << 2), 1 << 2) // bit 2: C
}

// ------------------------------------------------------------ across a page

// User mode, Sv39: virtual 0x1000 -> physical CODE_A, 0x2000 -> CODE_B,
// so a 4-byte instruction at virtual 0x1ffe has its first half at the
// end of CODE_A and its second half at the start of CODE_B, two pages
// that aren't next to each other. Tables as in paging_test.odin.
@(private = "file")
C_ROOT :: rv.RAM_BASE + 0x1_0000
@(private = "file")
C_LEVEL1 :: rv.RAM_BASE + 0x1_1000
@(private = "file")
C_LEVEL0 :: rv.RAM_BASE + 0x1_2000
@(private = "file")
CODE_A :: rv.RAM_BASE + 0x3_0000
@(private = "file")
CODE_B :: rv.RAM_BASE + 0x5_0000 // not CODE_A + 4096

@(private = "file")
two_page_program :: proc(map_second: bool) -> rv.Machine {
	machine := rv.machine_create(1024 * 1024, 16)
	pointer :: proc(table: u64) -> u64 {return (table >> 12) << 10 | rv.PTE_V}
	page :: proc(address: u64) -> u64 {return (address >> 12) << 10 | rv.PTE_V | rv.PTE_R | rv.PTE_X | rv.PTE_U}
	rv.machine_store(&machine, C_ROOT, 8, pointer(C_LEVEL1))
	rv.machine_store(&machine, C_LEVEL1, 8, pointer(C_LEVEL0))
	rv.machine_store(&machine, C_LEVEL0 + 1 * 8, 8, page(CODE_A))
	if map_second {
		rv.machine_store(&machine, C_LEVEL0 + 2 * 8, 8, page(CODE_B))
	}
	// addi a0, a0, 7 = 0x00750513: low half 0x0513 ends CODE_A, high half
	// 0x0075 starts CODE_B.
	rv.machine_store(&machine, CODE_A + 0xFFE, 2, 0x0513)
	rv.machine_store(&machine, CODE_B, 2, 0x0075)
	machine.cpu.csr.satp = rv.SATP_MODE_SV39 | C_ROOT >> 12
	machine.cpu.csr.mtvec = rv.RAM_BASE + 0x800
	machine.cpu.privilege = .User
	machine.cpu.pc = 0x1ffe
	return machine
}

@(test)
a_4_byte_instruction_can_cross_into_the_next_page :: proc(t: ^testing.T) {
	machine := two_page_program(true)
	defer rv.machine_destroy(&machine)
	a_before, _ := rv.machine_load(&machine, C_LEVEL0 + 1 * 8, 8)
	b_before, _ := rv.machine_load(&machine, C_LEVEL0 + 2 * 8, 8)

	// Each half comes through its own page's entry: the instruction runs.
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.regs[10], 7)
	testing.expect_value(t, machine.cpu.pc, 0x2002)
	// Both entries were used, so both get A; undo clears both.
	a_after, _ := rv.machine_load(&machine, C_LEVEL0 + 1 * 8, 8)
	b_after, _ := rv.machine_load(&machine, C_LEVEL0 + 2 * 8, 8)
	testing.expect_value(t, a_after, a_before | rv.PTE_A)
	testing.expect_value(t, b_after, b_before | rv.PTE_A)
	testing.expect(t, rv.machine_step_back(&machine))
	a_after, _ = rv.machine_load(&machine, C_LEVEL0 + 1 * 8, 8)
	b_after, _ = rv.machine_load(&machine, C_LEVEL0 + 2 * 8, 8)
	testing.expect_value(t, a_after, a_before)
	testing.expect_value(t, b_after, b_before)
}

@(test)
a_missing_second_page_faults_at_pc_plus_2 :: proc(t: ^testing.T) {
	machine := two_page_program(false)
	defer rv.machine_destroy(&machine)

	// The first half was fine; the second half's page isn't mapped:
	// mepc = the instruction, mtval = the address of the half that faulted.
	testing.expect(t, rv.machine_step(&machine) == nil) // into the handler
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Instruction_Page_Fault))
	testing.expect_value(t, machine.cpu.csr.mepc, 0x1ffe)
	testing.expect_value(t, machine.cpu.csr.mtval, 0x2000)
}

@(test)
the_table_holds_every_expansion :: proc(t: ^testing.T) {
	// The hart runs compressed instructions from compressed_table, built
	// at startup: for all 65536 two-byte values it must say what
	// expand_compressed says, 0 for an illegal one, and 0 for values
	// ending in 11 (not compressed).
	mismatches := 0
	for c in u32(0) ..< 65536 {
		want: u32
		if c & 0b11 != 0b11 {
			if full, ok := rv.expand_compressed(c); ok {
				want = full
			}
		}
		if rv.compressed_expansion(c) != want {
			mismatches += 1
		}
	}
	testing.expect_value(t, mismatches, 0)
	// The expansions the vector table above checks, through the table too.
	for vector in EXPANSIONS {
		testing.expect_value(t, rv.compressed_expansion(vector.compressed), vector.full)
	}
	testing.expect_value(t, rv.compressed_expansion(0), 0) // all zeros: illegal
}
