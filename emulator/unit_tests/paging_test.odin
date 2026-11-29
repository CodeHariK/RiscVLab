package rv_unit_tests

import "core:testing"
import rv "../core"

// Unit tests for paging (core/paging.odin, csr.odin): who may run
// SFENCE.VMA and touch satp, mstatus.TVM, the page walk (translate) on
// the worked example from the docs (paging): virtual 0x40203234 ->
// physical 0x80050234 through three tables, and real instructions
// running through it (fetches, loads, stores, atomics, page faults).

@(private = "file")
SFENCE_VMA :: u32(0x1200_0073) // sfence.vma zero, zero: forget every translation
@(private = "file")
SFENCE_VMA_A0_A1 :: u32(0x12b5_0073) // sfence.vma a0, a1: one address, one address space

// A machine whose first instruction is `instruction`, running in `mode`
// (set directly, as a fixture), with a trap handler.
@(private = "file")
machine_running :: proc(mode: rv.Privilege, instruction: u32) -> rv.Machine {
	machine := rv.machine_create(64 * 1024, 16)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(instruction))
	machine.cpu.csr.mtvec = rv.RAM_BASE + 0x800
	machine.cpu.privilege = mode
	return machine
}

@(test)
sfence_vma_runs_in_machine_and_supervisor_mode :: proc(t: ^testing.T) {
	// No TLB yet, so there is nothing to forget: it just runs on.
	for mode in ([2]rv.Privilege{.Machine, .Supervisor}) {
		machine := machine_running(mode, SFENCE_VMA)
		defer rv.machine_destroy(&machine)
		testing.expect(t, rv.machine_step(&machine) == nil)
		testing.expect_value(t, machine.cpu.pc, rv.RAM_BASE + 4)
		testing.expect_value(t, machine.cpu.csr.mcause, 0)
	}
	// rs1 and rs2 name one address and one address space: still legal.
	machine := machine_running(.Supervisor, SFENCE_VMA_A0_A1)
	defer rv.machine_destroy(&machine)
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.pc, rv.RAM_BASE + 4)
}

@(test)
sfence_vma_is_illegal_in_user_mode :: proc(t: ^testing.T) {
	// Page tables are the kernel's business.
	machine := machine_running(.User, SFENCE_VMA)
	defer rv.machine_destroy(&machine)
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Illegal_Instruction))
	testing.expect_value(t, machine.cpu.csr.mtval, u64(SFENCE_VMA))
}

@(test)
tvm_makes_sfence_vma_and_satp_illegal_in_supervisor_mode :: proc(t: ^testing.T) {
	// mstatus.TVM ("trap virtual memory"): machine mode, e.g. a
	// hypervisor, wants to see every page-table change.
	machine := machine_running(.Supervisor, SFENCE_VMA)
	defer rv.machine_destroy(&machine)
	machine.cpu.csr.mstatus |= rv.MSTATUS_TVM
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Illegal_Instruction))

	// satp too, read or write: csr_allowed says no in supervisor mode...
	cpu := &machine.cpu
	cpu.privilege = .Supervisor
	testing.expect(t, !rv.csr_allowed(cpu, rv.CSR_SATP))
	// ...but not in machine mode, and not without TVM.
	cpu.privilege = .Machine
	testing.expect(t, rv.csr_allowed(cpu, rv.CSR_SATP))
	cpu.privilege = .Supervisor
	cpu.csr.mstatus &= ~rv.MSTATUS_TVM
	testing.expect(t, rv.csr_allowed(cpu, rv.CSR_SATP))
}

@(test)
supervisor_mode_sets_sum_and_mxr_through_sstatus :: proc(t: ^testing.T) {
	// SUM and MXR are the kernel's own switches: sstatus reaches them.
	// TVM isn't: it is machine mode's.
	cpu: rv.Cpu
	cpu.csr.mstatus = rv.MSTATUS_RESET
	testing.expect(t, rv.csr_write(&cpu, rv.CSR_SSTATUS, rv.MSTATUS_SUM | rv.MSTATUS_MXR | rv.MSTATUS_TVM))
	testing.expect_value(t, cpu.csr.mstatus, rv.MSTATUS_RESET | rv.MSTATUS_SUM | rv.MSTATUS_MXR)
}

// ------------------------------------------------------------ the page walk

// The worked example's physical layout: three tables and the page.
@(private = "file")
ROOT :: rv.RAM_BASE + 0x1_0000 // level 2, satp points here
@(private = "file")
LEVEL1 :: rv.RAM_BASE + 0x1_1000
@(private = "file")
LEVEL0 :: rv.RAM_BASE + 0x1_2000
@(private = "file")
PAGE :: rv.RAM_BASE + 0x5_0000
// VPN[2] = 1, VPN[1] = 1, VPN[0] = 3, offset 0x234.
@(private = "file")
VIRTUAL :: u64(0x4020_3234)

// A PTE pointing to the next table (V only), and one for a page.
@(private = "file")
pointer_to :: proc(table: u64) -> u64 {
	return (table >> 12) << 10 | rv.PTE_V
}
@(private = "file")
page_entry :: proc(page: u64, flags: u64) -> u64 {
	return (page >> 12) << 10 | flags | rv.PTE_V
}

// A machine in `mode` with satp in Sv39 mode and the example's tables;
// the last entry gets `flags`. (satp is set directly, so no instruction
// is needed.)
@(private = "file")
machine_with_page_tables :: proc(mode: rv.Privilege, flags: u64) -> rv.Machine {
	machine := rv.machine_create(1024 * 1024, 0)
	rv.machine_store(&machine, ROOT + 1 * 8, 8, pointer_to(LEVEL1))
	rv.machine_store(&machine, LEVEL1 + 1 * 8, 8, pointer_to(LEVEL0))
	rv.machine_store(&machine, LEVEL0 + 3 * 8, 8, page_entry(PAGE, flags))
	machine.cpu.csr.satp = rv.SATP_MODE_SV39 | ROOT >> 12
	machine.cpu.privilege = mode
	return machine
}

@(private = "file")
walk :: proc(machine: ^rv.Machine, virtual: u64, access: rv.Access_Kind) -> (rv.Translation, rv.Trap_Cause, bool) {
	return rv.translate(&machine.cpu, &machine.bus, virtual, access)
}

@(test)
the_worked_example_translates :: proc(t: ^testing.T) {
	// The kernel (supervisor mode) loads from 0x40203234; the page is
	// readable and writable (R W), not a user page.
	machine := machine_with_page_tables(.Supervisor, rv.PTE_R | rv.PTE_W)
	defer rv.machine_destroy(&machine)

	// The entries the walk reads, as in the docs.
	entry, _ := rv.machine_load(&machine, ROOT + 8, 8)
	testing.expect_value(t, entry, 0x2000_4401) // level 2 [1]: next table at 0x80011000
	entry, _ = rv.machine_load(&machine, LEVEL1 + 8, 8)
	testing.expect_value(t, entry, 0x2000_4801) // level 1 [1]: next table at 0x80012000
	entry, _ = rv.machine_load(&machine, LEVEL0 + 3 * 8, 8)
	testing.expect_value(t, entry, 0x2001_4007) // level 0 [3]: the page at 0x80050000, R W V

	translation, _, ok := walk(&machine, VIRTUAL, .Load)
	testing.expect(t, ok)
	testing.expect_value(t, translation.physical, 0x8005_0234) // page + offset
	testing.expect_value(t, translation.pte_address, 0x8001_2018) // the leaf entry
	testing.expect_value(t, translation.level, 0) // a 4 KiB page
	// Any address in the same page lands in the same physical page.
	translation, _, _ = walk(&machine, 0x4020_3ff8, .Store)
	testing.expect_value(t, translation.physical, 0x8005_0ff8)
}

@(test)
bare_mode_and_machine_mode_use_addresses_as_they_are :: proc(t: ^testing.T) {
	// Machine mode is never translated...
	machine := machine_with_page_tables(.Machine, rv.PTE_R)
	defer rv.machine_destroy(&machine)
	translation, _, ok := walk(&machine, VIRTUAL, .Load)
	testing.expect(t, ok)
	testing.expect_value(t, translation.physical, VIRTUAL)
	// ...and with satp in Bare mode nothing is.
	machine.cpu.privilege = .User
	machine.cpu.csr.satp = 0
	translation, _, ok = walk(&machine, VIRTUAL, .Store)
	testing.expect(t, ok)
	testing.expect_value(t, translation.physical, VIRTUAL)
}

@(test)
each_access_needs_its_permission :: proc(t: ^testing.T) {
	// A read-only page (R): loads work, stores and fetches fault, each
	// with its own cause.
	machine := machine_with_page_tables(.Supervisor, rv.PTE_R)
	defer rv.machine_destroy(&machine)
	_, _, ok := walk(&machine, VIRTUAL, .Load)
	testing.expect(t, ok)
	_, fault, stored := walk(&machine, VIRTUAL, .Store)
	testing.expect(t, !stored)
	testing.expect_value(t, fault, rv.Trap_Cause.Store_Page_Fault)
	fetched: bool
	_, fault, fetched = walk(&machine, VIRTUAL, .Fetch)
	testing.expect(t, !fetched)
	testing.expect_value(t, fault, rv.Trap_Cause.Instruction_Page_Fault)
}

@(test)
user_mode_needs_the_u_bit :: proc(t: ^testing.T) {
	// The same tables, from user mode: without U the page is the
	// kernel's, so the load faults.
	machine := machine_with_page_tables(.User, rv.PTE_R | rv.PTE_W)
	defer rv.machine_destroy(&machine)
	_, fault, ok := walk(&machine, VIRTUAL, .Load)
	testing.expect(t, !ok)
	testing.expect_value(t, fault, rv.Trap_Cause.Load_Page_Fault)

	// With U (leaf entry 0x20014017) it is the process's own page.
	rv.machine_store(&machine, LEVEL0 + 3 * 8, 8, page_entry(PAGE, rv.PTE_R | rv.PTE_W | rv.PTE_U))
	translation: rv.Translation
	translation, _, ok = walk(&machine, VIRTUAL, .Load)
	testing.expect(t, ok)
	testing.expect_value(t, translation.pte, 0x2001_4017)
	testing.expect_value(t, translation.physical, 0x8005_0234)
}

@(test)
supervisor_mode_reaches_user_pages_only_with_sum :: proc(t: ^testing.T) {
	// A user page (R W X U) from supervisor mode.
	machine := machine_with_page_tables(.Supervisor, rv.PTE_R | rv.PTE_W | rv.PTE_X | rv.PTE_U)
	defer rv.machine_destroy(&machine)
	_, _, ok := walk(&machine, VIRTUAL, .Load)
	testing.expect(t, !ok) // SUM = 0: the kernel may not touch it
	machine.cpu.csr.mstatus |= rv.MSTATUS_SUM
	_, _, ok = walk(&machine, VIRTUAL, .Store)
	testing.expect(t, ok) // SUM = 1: loads and stores may
	_, _, ok = walk(&machine, VIRTUAL, .Fetch)
	testing.expect(t, !ok) // but never run user code
}

@(test)
mxr_lets_loads_read_execute_only_pages :: proc(t: ^testing.T) {
	machine := machine_with_page_tables(.Supervisor, rv.PTE_X) // execute only
	defer rv.machine_destroy(&machine)
	_, _, ok := walk(&machine, VIRTUAL, .Load)
	testing.expect(t, !ok)
	machine.cpu.csr.mstatus |= rv.MSTATUS_MXR
	_, _, ok = walk(&machine, VIRTUAL, .Load)
	testing.expect(t, ok)
}

@(test)
broken_entries_fault :: proc(t: ^testing.T) {
	machine := machine_with_page_tables(.Supervisor, rv.PTE_R | rv.PTE_W)
	defer rv.machine_destroy(&machine)

	// W without R is reserved.
	rv.machine_store(&machine, LEVEL0 + 3 * 8, 8, page_entry(PAGE, rv.PTE_W))
	_, fault, ok := walk(&machine, VIRTUAL, .Store)
	testing.expect(t, !ok)
	testing.expect_value(t, fault, rv.Trap_Cause.Store_Page_Fault)

	// Level 1's entry not valid (V = 0): nothing is mapped there.
	rv.machine_store(&machine, LEVEL1 + 1 * 8, 8, 0)
	_, fault, ok = walk(&machine, VIRTUAL, .Load)
	testing.expect(t, !ok)
	testing.expect_value(t, fault, rv.Trap_Cause.Load_Page_Fault)

	// A pointer at level 0, where only pages may be.
	rv.machine_store(&machine, LEVEL1 + 1 * 8, 8, pointer_to(LEVEL0))
	rv.machine_store(&machine, LEVEL0 + 3 * 8, 8, pointer_to(PAGE))
	_, _, ok = walk(&machine, VIRTUAL, .Load)
	testing.expect(t, !ok)
}

@(test)
addresses_outside_the_39_bits_fault :: proc(t: ^testing.T) {
	// Bits 63..39 must all copy bit 38. In 1 << 39 | 0x40203234 bit 38
	// is 0 but bit 39 is 1: not a 39-bit address, so it faults before
	// the walk even starts.
	machine := machine_with_page_tables(.Supervisor, rv.PTE_R)
	defer rv.machine_destroy(&machine)
	_, fault, ok := walk(&machine, u64(1) << 39 | VIRTUAL, .Load)
	testing.expect(t, !ok)
	testing.expect_value(t, fault, rv.Trap_Cause.Load_Page_Fault)
}

@(test)
superpages_map_2_mib_at_once :: proc(t: ^testing.T) {
	// Level 1's entry is itself a page (R W): a 2 MiB superpage, so the
	// walk stops there and the low 21 bits come from the address.
	machine := machine_with_page_tables(.Supervisor, rv.PTE_R)
	defer rv.machine_destroy(&machine)
	big := rv.RAM_BASE + 0x20_0000 // 2 MiB aligned
	rv.machine_store(&machine, LEVEL1 + 1 * 8, 8, page_entry(big, rv.PTE_R | rv.PTE_W))
	translation, _, ok := walk(&machine, VIRTUAL, .Load)
	testing.expect(t, ok)
	testing.expect_value(t, translation.level, 1)
	testing.expect_value(t, translation.physical, big + (VIRTUAL & 0x1f_ffff)) // 0x80203234

	// A superpage must start on its size: one 4 KiB page off is a fault.
	rv.machine_store(&machine, LEVEL1 + 1 * 8, 8, page_entry(big + 0x1000, rv.PTE_R))
	_, _, ok = walk(&machine, VIRTUAL, .Load)
	testing.expect(t, !ok)
}

@(test)
a_page_table_outside_ram_is_an_access_fault :: proc(t: ^testing.T) {
	// satp pointing at nothing: the walk can't read the entry, which is
	// an access fault, not a page fault.
	machine := machine_with_page_tables(.Supervisor, rv.PTE_R)
	defer rv.machine_destroy(&machine)
	machine.cpu.csr.satp = rv.SATP_MODE_SV39 | 0x1000 // root at 0x1000000: no RAM there
	_, fault, ok := walk(&machine, VIRTUAL, .Load)
	testing.expect(t, !ok)
	testing.expect_value(t, fault, rv.Trap_Cause.Load_Access_Fault)
}

// ------------------------------------------------------------ instructions through the page table

// The walkthrough's user program: its code page at virtual 0x1000 and
// its data page at 0x2000, both user pages; nothing at 0x3000.
@(private = "file")
CODE_PAGE :: rv.RAM_BASE + 0x2_0000 // physical
@(private = "file")
DATA_PAGE :: rv.RAM_BASE + 0x2_1000
@(private = "file")
LD_A0_0_A1 :: u32(0x0005_b503) // ld a0, 0(a1)
@(private = "file")
SD_A0_0_A2 :: u32(0x00a6_3023) // sd a0, 0(a2)
@(private = "file")
AMOADD_D_A3_A4_A1 :: u32(0x00e5_b6af) // amoadd.d a3, a4, (a1)
@(private = "file")
CSRW_SATP_T0 :: u32(0x1802_9073) // csrw satp, t0
@(private = "file")
LI_A0_7 :: u32(0x0070_0513) // addi a0, zero, 7

// A user-mode machine at virtual pc 0x1000, with the two pages mapped
// (virtual 0x1000 and 0x2000 are VPN[0] = 1 and 2, under VPN[2] = VPN[1]
// = 0) and `code` at the start of the code page. Traps go to machine mode.
@(private = "file")
user_program :: proc(code: ..u32) -> rv.Machine {
	machine := rv.machine_create(1024 * 1024, 16)
	rv.machine_store(&machine, ROOT + 0 * 8, 8, pointer_to(LEVEL1))
	rv.machine_store(&machine, LEVEL1 + 0 * 8, 8, pointer_to(LEVEL0))
	rv.machine_store(&machine, LEVEL0 + 1 * 8, 8, page_entry(CODE_PAGE, rv.PTE_R | rv.PTE_X | rv.PTE_U))
	rv.machine_store(&machine, LEVEL0 + 2 * 8, 8, page_entry(DATA_PAGE, rv.PTE_R | rv.PTE_W | rv.PTE_U))
	for instruction, index in code {
		rv.machine_store(&machine, CODE_PAGE + u64(index) * 4, 4, u64(instruction))
	}
	machine.cpu.csr.satp = rv.SATP_MODE_SV39 | ROOT >> 12
	machine.cpu.csr.mtvec = rv.RAM_BASE + 0x800 // physical: machine mode isn't translated
	machine.cpu.privilege = .User
	machine.cpu.pc = 0x1000
	return machine
}

@(test)
a_user_program_runs_through_the_page_table :: proc(t: ^testing.T) {
	machine := user_program(LD_A0_0_A1, SD_A0_0_A2)
	defer rv.machine_destroy(&machine)
	rv.machine_store(&machine, DATA_PAGE + 8, 8, 0x1234) // at virtual 0x2008
	machine.cpu.regs[11] = 0x2008 // a1
	machine.cpu.regs[12] = 0x2010 // a2

	// The debugger's peek goes through the page table like a fetch.
	instruction, ok := rv.machine_peek_instruction(&machine, 0x1000)
	testing.expect(t, ok)
	testing.expect_value(t, instruction, LD_A0_0_A1)

	// Step 1: fetched from physical 0x80020000; loads virtual 0x2008 =
	// physical 0x80021008.
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.regs[10], 0x1234) // a0
	testing.expect_value(t, machine.cpu.pc, 0x1004) // still virtual

	// Step 2: stores to virtual 0x2010 = physical 0x80021010.
	testing.expect(t, rv.machine_step(&machine) == nil)
	stored, _ := rv.machine_load(&machine, DATA_PAGE + 0x10, 8)
	testing.expect_value(t, stored, 0x1234)

	// Undo puts the physical bytes back.
	testing.expect(t, rv.machine_step_back(&machine))
	stored, _ = rv.machine_load(&machine, DATA_PAGE + 0x10, 8)
	testing.expect_value(t, stored, 0)
}

@(test)
a_store_to_an_unmapped_page_faults :: proc(t: ^testing.T) {
	machine := user_program(LD_A0_0_A1, SD_A0_0_A2)
	defer rv.machine_destroy(&machine)
	machine.cpu.regs[11] = 0x2008
	machine.cpu.regs[12] = 0x3000 // a2: nothing mapped there
	rv.machine_step(&machine) // the load works

	// The store: Store_Page_Fault, with the virtual address in mtval and
	// the store itself in mepc. Machine mode takes it (no medeleg here).
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Store_Page_Fault))
	testing.expect_value(t, machine.cpu.csr.mtval, 0x3000)
	testing.expect_value(t, machine.cpu.csr.mepc, 0x1004)
	testing.expect_value(t, machine.cpu.privilege, rv.Privilege.Machine)
}

@(test)
fetching_needs_a_mapped_executable_page :: proc(t: ^testing.T) {
	// pc on the unmapped 0x3000: Instruction_Page_Fault, mtval = pc.
	machine := user_program(LD_A0_0_A1)
	defer rv.machine_destroy(&machine)
	machine.cpu.pc = 0x3000
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Instruction_Page_Fault))
	testing.expect_value(t, machine.cpu.csr.mtval, 0x3000)

	// pc on the data page: mapped, but no X.
	machine2 := user_program(LD_A0_0_A1)
	defer rv.machine_destroy(&machine2)
	machine2.cpu.pc = 0x2000
	rv.machine_step(&machine2)
	testing.expect_value(t, machine2.cpu.csr.mcause, u64(rv.Trap_Cause.Instruction_Page_Fault))
}

@(test)
an_access_crossing_into_the_next_page_is_misaligned :: proc(t: ^testing.T) {
	// 8 bytes at 0x2ffc would be 4 on this page and 4 on the next: this
	// hart calls that misaligned rather than translating twice.
	machine := user_program(LD_A0_0_A1)
	defer rv.machine_destroy(&machine)
	machine.cpu.regs[11] = 0x2ffc
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Load_Address_Misaligned))
	testing.expect_value(t, machine.cpu.csr.mtval, 0x2ffc)
}

@(test)
atomics_go_through_the_page_table :: proc(t: ^testing.T) {
	machine := user_program(AMOADD_D_A3_A4_A1)
	defer rv.machine_destroy(&machine)
	rv.machine_store(&machine, DATA_PAGE + 8, 8, 41)
	machine.cpu.regs[11] = 0x2008 // a1: the counter's virtual address
	machine.cpu.regs[14] = 1 // a4
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.regs[13], 41) // a3: the old value
	counter, _ := rv.machine_load(&machine, DATA_PAGE + 8, 8)
	testing.expect_value(t, counter, 42) // incremented in physical memory
}

@(test)
writing_satp_turns_paging_on_for_the_next_fetch :: proc(t: ^testing.T) {
	// A kernel in supervisor mode, running at physical 0x80000000, turns
	// paging on. Its next instruction is fetched through the page table at
	// once, so the table must map the kernel where it already is: an
	// identity map. Here one 1 GiB superpage at level 2 (VPN[2] = 2:
	// virtual 0x80000000..0xbfffffff -> the same physical addresses).
	machine := rv.machine_create(1024 * 1024, 16)
	defer rv.machine_destroy(&machine)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(CSRW_SATP_T0))
	rv.machine_store(&machine, rv.RAM_BASE + 4, 4, u64(LI_A0_7))
	rv.machine_store(&machine, ROOT + 2 * 8, 8, page_entry(rv.RAM_BASE, rv.PTE_R | rv.PTE_W | rv.PTE_X))
	machine.cpu.privilege = .Supervisor
	machine.cpu.regs[5] = rv.SATP_MODE_SV39 | ROOT >> 12 // t0
	machine.cpu.csr.mtvec = rv.RAM_BASE + 0x800

	rv.machine_step(&machine) // csrw satp: paging is on
	testing.expect(t, rv.fetch_paging_on(&machine.cpu))
	testing.expect(t, rv.machine_step(&machine) == nil) // fetched through the identity map
	testing.expect_value(t, machine.cpu.regs[10], 7)

	// Without the identity map, the very next fetch has nowhere to go.
	machine2 := rv.machine_create(1024 * 1024, 16)
	defer rv.machine_destroy(&machine2)
	rv.machine_store(&machine2, rv.RAM_BASE, 4, u64(CSRW_SATP_T0))
	machine2.cpu.privilege = .Supervisor
	machine2.cpu.regs[5] = rv.SATP_MODE_SV39 | ROOT >> 12
	machine2.cpu.csr.mtvec = rv.RAM_BASE + 0x800
	rv.machine_step(&machine2)
	rv.machine_step(&machine2)
	testing.expect_value(t, machine2.cpu.csr.mcause, u64(rv.Trap_Cause.Instruction_Page_Fault))
	testing.expect_value(t, machine2.cpu.csr.mtval, rv.RAM_BASE + 4)
}

// ------------------------------------------------------------ the A and D bits

// Where user_program's two leaf entries are: virtual 0x1000 (code) and
// 0x2000 (data) are entries 1 and 2 of the level-0 table.
@(private = "file")
CODE_ENTRY :: LEVEL0 + 1 * 8
@(private = "file")
DATA_ENTRY :: LEVEL0 + 2 * 8

@(private = "file")
entry_at :: proc(machine: ^rv.Machine, address: u64) -> u64 {
	value, _ := rv.machine_load(machine, address, 8)
	return value
}

@(test)
a_load_marks_both_its_pages_accessed :: proc(t: ^testing.T) {
	machine := user_program(LD_A0_0_A1)
	defer rv.machine_destroy(&machine)
	machine.cpu.regs[11] = 0x2008 // a1
	code_before := entry_at(&machine, CODE_ENTRY)
	data_before := entry_at(&machine, DATA_ENTRY)

	// Peeking (the debugger) walks the table but marks nothing.
	_, _ = rv.machine_peek_instruction(&machine, 0x1000)
	_, _, _ = rv.translate(&machine.cpu, &machine.bus, 0x2008, .Load)
	testing.expect_value(t, entry_at(&machine, CODE_ENTRY), code_before)
	testing.expect_value(t, entry_at(&machine, DATA_ENTRY), data_before)

	// The step: the fetch sets A in the code page's entry, the load sets
	// A in the data page's. Neither is written, so no D.
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, entry_at(&machine, CODE_ENTRY), code_before | rv.PTE_A)
	testing.expect_value(t, entry_at(&machine, DATA_ENTRY), data_before | rv.PTE_A)
	testing.expect_value(t, machine.cpu.debug_undo.pte_changes, 2)
}

@(test)
a_store_marks_its_page_dirty_and_undo_clears_it :: proc(t: ^testing.T) {
	machine := user_program(SD_A0_0_A2)
	defer rv.machine_destroy(&machine)
	machine.cpu.regs[10] = 0x55 // a0
	machine.cpu.regs[12] = 0x2010 // a2
	code_before := entry_at(&machine, CODE_ENTRY)
	data_before := entry_at(&machine, DATA_ENTRY)

	// The store sets A and D in the data page's entry; the code page
	// only gets A (it was fetched, not written).
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, entry_at(&machine, CODE_ENTRY), code_before | rv.PTE_A)
	testing.expect_value(t, entry_at(&machine, DATA_ENTRY), data_before | rv.PTE_A | rv.PTE_D)

	// Undo puts back the stored bytes and both entries.
	testing.expect(t, rv.machine_step_back(&machine))
	stored, _ := rv.machine_load(&machine, DATA_PAGE + 0x10, 8)
	testing.expect_value(t, stored, 0)
	testing.expect_value(t, entry_at(&machine, CODE_ENTRY), code_before)
	testing.expect_value(t, entry_at(&machine, DATA_ENTRY), data_before)
}

@(test)
entries_already_marked_are_not_written :: proc(t: ^testing.T) {
	machine := user_program(SD_A0_0_A2)
	defer rv.machine_destroy(&machine)
	machine.cpu.regs[12] = 0x2010 // a2
	// The OS (or an earlier step) already set them.
	rv.machine_store(&machine, CODE_ENTRY, 8, entry_at(&machine, CODE_ENTRY) | rv.PTE_A)
	rv.machine_store(&machine, DATA_ENTRY, 8, entry_at(&machine, DATA_ENTRY) | rv.PTE_A | rv.PTE_D)

	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.debug_undo.pte_changes, 0) // nothing to undo
}

@(test)
code_and_data_on_one_page_mark_one_entry_twice :: proc(t: ^testing.T) {
	machine := user_program(SD_A0_0_A2)
	defer rv.machine_destroy(&machine)
	// Make the code page writable too, and store into it at 0x1100.
	shared := entry_at(&machine, CODE_ENTRY) | rv.PTE_W
	rv.machine_store(&machine, CODE_ENTRY, 8, shared)
	machine.cpu.regs[12] = 0x1100 // a2

	// The fetch adds A, then the store adds D, to the same entry.
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, entry_at(&machine, CODE_ENTRY), shared | rv.PTE_A | rv.PTE_D)
	undo := machine.cpu.debug_undo
	testing.expect_value(t, undo.pte_changes, 2)
	testing.expect_value(t, undo.pte_old[0], shared) // before the fetch
	testing.expect_value(t, undo.pte_old[1], shared | rv.PTE_A) // before the store

	// Undo goes newest first, so the entry ends as it started.
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect_value(t, entry_at(&machine, CODE_ENTRY), shared)
}

@(test)
undo_clears_a_when_the_load_after_the_fetch_faults :: proc(t: ^testing.T) {
	machine := user_program(LD_A0_0_A1)
	defer rv.machine_destroy(&machine)
	machine.cpu.regs[11] = 0x3000 // a1: nothing mapped there
	code_before := entry_at(&machine, CODE_ENTRY)

	// The fetch worked and set A; then the load page-faulted into the
	// machine-mode handler.
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Load_Page_Fault))
	testing.expect_value(t, entry_at(&machine, CODE_ENTRY), code_before | rv.PTE_A)

	// Stepping back over the trap clears A too.
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect_value(t, entry_at(&machine, CODE_ENTRY), code_before)
}

// ------------------------------------------------------------ mstatus.MPRV

// user_program's tables, with the hart in machine mode running the code
// at its physical address, and mstatus = `mstatus`.
@(private = "file")
machine_mode_program :: proc(mstatus: u64, code: ..u32) -> rv.Machine {
	machine := user_program(..code)
	machine.cpu.privilege = .Machine
	machine.cpu.pc = CODE_PAGE // fetches are never translated in machine mode
	machine.cpu.csr.mstatus = mstatus
	return machine
}

@(test)
mprv_makes_machine_loads_use_mpp_s_page_table :: proc(t: ^testing.T) {
	// MPRV = 1, MPP = user: machine mode's load uses the user's view, so
	// virtual 0x2008 reads physical 0x80021008.
	machine := machine_mode_program(rv.MSTATUS_MPRV | rv.mstatus_with_mpp(0, .User), LD_A0_0_A1)
	defer rv.machine_destroy(&machine)
	rv.machine_store(&machine, DATA_PAGE + 8, 8, 0x1234)
	machine.cpu.regs[11] = 0x2008 // a1

	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.regs[10], 0x1234) // a0
	testing.expect_value(t, machine.cpu.privilege, rv.Privilege.Machine) // never left machine mode
}

@(test)
mprv_page_faults_like_the_mode_it_borrows :: proc(t: ^testing.T) {
	// Nothing at virtual 0x3000: a page fault, with the virtual address.
	machine := machine_mode_program(rv.MSTATUS_MPRV | rv.mstatus_with_mpp(0, .User), SD_A0_0_A2)
	defer rv.machine_destroy(&machine)
	machine.cpu.regs[12] = 0x3000 // a2

	testing.expect(t, rv.machine_step(&machine) == nil) // into the machine-mode handler
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Store_Page_Fault))
	testing.expect_value(t, machine.cpu.csr.mtval, 0x3000)

	// MPP = supervisor and SUM = 0: the user data page is off limits too.
	machine2 := machine_mode_program(rv.MSTATUS_MPRV | rv.mstatus_with_mpp(0, .Supervisor), LD_A0_0_A1)
	defer rv.machine_destroy(&machine2)
	machine2.cpu.regs[11] = 0x2008 // a1
	testing.expect(t, rv.machine_step(&machine2) == nil)
	testing.expect_value(t, machine2.cpu.csr.mcause, u64(rv.Trap_Cause.Load_Page_Fault))
}

@(test)
mprv_changes_nothing_with_mpp_machine_or_mprv_off :: proc(t: ^testing.T) {
	// MPP = machine: addresses stay physical, even with MPRV on.
	machine := machine_mode_program(rv.MSTATUS_MPRV | rv.mstatus_with_mpp(0, .Machine), LD_A0_0_A1)
	defer rv.machine_destroy(&machine)
	rv.machine_store(&machine, DATA_PAGE + 8, 8, 0x77)
	machine.cpu.regs[11] = DATA_PAGE + 8 // a1: a physical address
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.regs[10], 0x77)

	// MPRV off: 0x2008 is a physical address with no RAM: an access fault.
	machine2 := machine_mode_program(rv.mstatus_with_mpp(0, .User), LD_A0_0_A1)
	defer rv.machine_destroy(&machine2)
	machine2.cpu.regs[11] = 0x2008 // a1
	testing.expect(t, rv.machine_step(&machine2) == nil)
	testing.expect_value(t, machine2.cpu.csr.mcause, u64(rv.Trap_Cause.Load_Access_Fault))
}

@(test)
mret_and_sret_clear_mprv_when_leaving_machine_mode :: proc(t: ^testing.T) {
	MRET :: u32(0x3020_0073)
	SRET :: u32(0x1020_0073)
	// mret to user mode: MPRV goes.
	machine := machine_running(.Machine, MRET)
	defer rv.machine_destroy(&machine)
	machine.cpu.csr.mstatus = rv.MSTATUS_MPRV | rv.mstatus_with_mpp(0, .User)
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, machine.cpu.csr.mstatus & rv.MSTATUS_MPRV, 0)

	// mret that stays in machine mode (MPP = machine): MPRV stays.
	machine2 := machine_running(.Machine, MRET)
	defer rv.machine_destroy(&machine2)
	machine2.cpu.csr.mstatus = rv.MSTATUS_MPRV | rv.mstatus_with_mpp(0, .Machine)
	testing.expect(t, rv.machine_step(&machine2) == nil)
	testing.expect(t, machine2.cpu.csr.mstatus & rv.MSTATUS_MPRV != 0)

	// sret always goes below machine mode: MPRV goes.
	machine3 := machine_running(.Machine, SRET)
	defer rv.machine_destroy(&machine3)
	machine3.cpu.csr.mstatus = rv.MSTATUS_MPRV
	testing.expect(t, rv.machine_step(&machine3) == nil)
	testing.expect_value(t, machine3.cpu.csr.mstatus & rv.MSTATUS_MPRV, 0)
}

// ------------------------------------------------------------ the traced walk (debugger)

@(test)
the_trace_shows_each_entry_of_the_worked_example :: proc(t: ^testing.T) {
	machine := machine_with_page_tables(.Supervisor, rv.PTE_R | rv.PTE_W)
	defer rv.machine_destroy(&machine)

	translation, _, ok, trace := rv.translate_traced(&machine.cpu, &machine.bus, VIRTUAL, .Load)
	testing.expect(t, ok)
	testing.expect_value(t, translation.physical, PAGE + 0x234) // the same answer as translate
	testing.expect(t, trace.translated)
	testing.expect_value(t, trace.privilege, rv.Privilege.Supervisor)
	testing.expect_value(t, trace.fault, rv.Walk_Fault.None)
	// Three entries, top level first: VPN[2] = 1, VPN[1] = 1, VPN[0] = 3.
	testing.expect_value(t, trace.count, 3)
	testing.expect_value(t, trace.levels[0].pte_address, ROOT + 1 * 8)
	testing.expect_value(t, trace.levels[1].pte_address, LEVEL1 + 1 * 8)
	testing.expect_value(t, trace.levels[2].pte_address, LEVEL0 + 3 * 8)
	testing.expect_value(t, trace.levels[2].vpn, 3)
	testing.expect_value(t, trace.levels[2].level, 0)
}

@(test)
the_trace_says_why_a_walk_faults :: proc(t: ^testing.T) {
	// User mode, and the page has no U: stops at the last entry.
	machine := machine_with_page_tables(.User, rv.PTE_R | rv.PTE_W)
	defer rv.machine_destroy(&machine)
	_, fault, ok, trace := rv.translate_traced(&machine.cpu, &machine.bus, VIRTUAL, .Load)
	testing.expect(t, !ok)
	testing.expect_value(t, fault, rv.Trap_Cause.Load_Page_Fault)
	testing.expect_value(t, trace.fault, rv.Walk_Fault.Not_User_Page)
	testing.expect_value(t, trace.count, 3)

	// Nothing mapped at VPN[2] = 0: stops after one entry, V = 0.
	_, _, _, trace = rv.translate_traced(&machine.cpu, &machine.bus, 0x1000, .Load)
	testing.expect_value(t, trace.fault, rv.Walk_Fault.Not_Valid)
	testing.expect_value(t, trace.count, 1)

	// A store to a read-only page (supervisor mode).
	machine.cpu.privilege = .Supervisor
	rv.machine_store(&machine, LEVEL0 + 3 * 8, 8, page_entry(PAGE, rv.PTE_R))
	_, _, _, trace = rv.translate_traced(&machine.cpu, &machine.bus, VIRTUAL, .Store)
	testing.expect_value(t, trace.fault, rv.Walk_Fault.Not_Writable)

	// Machine mode: no walk at all.
	machine.cpu.privilege = .Machine
	_, _, ok, trace = rv.translate_traced(&machine.cpu, &machine.bus, VIRTUAL, .Load)
	testing.expect(t, ok)
	testing.expect(t, !trace.translated)
	testing.expect_value(t, trace.count, 0)
}

