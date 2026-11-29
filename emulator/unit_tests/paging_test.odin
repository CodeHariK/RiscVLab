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
// the last entry gets `flags`. (satp is set directly: the CSR still
// takes only Bare mode.)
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
	testing.expect(t, rv.paging_on(&machine.cpu))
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
