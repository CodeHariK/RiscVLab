package rv_unit_tests

import "core:testing"
import rv "../core"

// Unit tests for the TLB (core/tlb.odin): a second access to a page uses
// the remembered translation, even after the page table changed, until
// sfence.vma or a satp write; a store still sets D; entries are kept per
// privilege; clearing SUM and stepping back empty it.
//
// The page tables: the code runs in supervisor mode at the addresses it
// is at (a 1 GiB page maps 0x80000000.. to itself), and virtual 0x40203234
// (the worked example in paging_test.odin) is the data, on PAGE or PAGE2.

@(private = "file")
ROOT :: rv.RAM_BASE + 0x1_0000
@(private = "file")
LEVEL1 :: rv.RAM_BASE + 0x1_1000
@(private = "file")
LEVEL0 :: rv.RAM_BASE + 0x1_2000
@(private = "file")
PAGE :: rv.RAM_BASE + 0x5_0000 // holds 0x11 at the data's offset
@(private = "file")
PAGE2 :: rv.RAM_BASE + 0x6_0000 // holds 0x22
@(private = "file")
DATA :: u64(0x4020_3234) // VPN[2] = 1, VPN[1] = 1, VPN[0] = 3, offset 0x234

@(private = "file")
LD_A1_A0 :: u32(0x0005_3583) // ld a1, 0(a0)
@(private = "file")
SD_A1_A0 :: u32(0x00b5_3023) // sd a1, 0(a0)
@(private = "file")
SFENCE_VMA :: u32(0x1200_0073) // sfence.vma zero, zero
@(private = "file")
CSRW_SATP_A3 :: u32(0x1806_9073) // csrw satp, a3
@(private = "file")
CSRC_SSTATUS_A2 :: u32(0x1006_3073) // csrc sstatus, a2

@(private = "file")
pointer_to :: proc(table: u64) -> u64 {return (table >> 12) << 10 | rv.PTE_V}
@(private = "file")
page_entry :: proc(page: u64, flags: u64) -> u64 {return (page >> 12) << 10 | flags | rv.PTE_V}

// The data's leaf entry, in RAM.
@(private = "file")
LEAF :: LEVEL0 + 3 * 8

// Supervisor mode, paging on, the data page with `flags`, and `program`
// at RAM_BASE; a0 = the data's address. A trap goes to RAM_BASE + 0x800.
@(private = "file")
machine_with_tlb :: proc(flags: u64, program: []u32) -> rv.Machine {
	machine := rv.machine_create(1024 * 1024, 16)
	for instruction, index in program {
		rv.machine_store(&machine, rv.RAM_BASE + 4 * u64(index), 4, u64(instruction))
	}
	rv.machine_store(&machine, ROOT + 2 * 8, 8, page_entry(rv.RAM_BASE, rv.PTE_R | rv.PTE_W | rv.PTE_X | rv.PTE_A | rv.PTE_D))
	rv.machine_store(&machine, ROOT + 1 * 8, 8, pointer_to(LEVEL1))
	rv.machine_store(&machine, LEVEL1 + 1 * 8, 8, pointer_to(LEVEL0))
	rv.machine_store(&machine, LEAF, 8, page_entry(PAGE, flags))
	rv.machine_store(&machine, PAGE + 0x234, 8, 0x11)
	rv.machine_store(&machine, PAGE2 + 0x234, 8, 0x22)
	machine.cpu.csr.satp = rv.SATP_MODE_SV39 | ROOT >> 12
	machine.cpu.csr.mtvec = rv.RAM_BASE + 0x800
	machine.cpu.privilege = .Supervisor
	machine.cpu.regs[10] = DATA // a0
	return machine
}

// Points the data's entry at PAGE2 behind the hart's back: straight into
// RAM, as a kernel's store would (machine_store would empty the TLB).
@(private = "file")
move_the_data_to_page2 :: proc(machine: ^rv.Machine) {
	bytes, _ := rv.bus_ram_slice(&machine.bus, LEAF, 8)
	(^u64)(raw_data(bytes))^ = page_entry(PAGE2, rv.PTE_R | rv.PTE_A)
}

@(test)
the_tlb_keeps_a_translation_until_sfence_vma :: proc(t: ^testing.T) {
	machine := machine_with_tlb(rv.PTE_R, {LD_A1_A0, LD_A1_A0, SFENCE_VMA, LD_A1_A0})
	defer rv.machine_destroy(&machine)
	rv.machine_step(&machine) // walks: PAGE
	testing.expect_value(t, machine.cpu.regs[11], 0x11)
	move_the_data_to_page2(&machine)
	rv.machine_step(&machine) // the TLB still says PAGE (the spec allows it)
	testing.expect_value(t, machine.cpu.regs[11], 0x11)
	rv.machine_step(&machine) // sfence.vma: forget
	rv.machine_step(&machine) // walks again: PAGE2
	testing.expect_value(t, machine.cpu.regs[11], 0x22)
}

@(test)
writing_satp_empties_the_tlb :: proc(t: ^testing.T) {
	machine := machine_with_tlb(rv.PTE_R, {LD_A1_A0, CSRW_SATP_A3, LD_A1_A0})
	defer rv.machine_destroy(&machine)
	machine.cpu.regs[13] = machine.cpu.csr.satp // a3: the same table
	rv.machine_step(&machine)
	move_the_data_to_page2(&machine)
	rv.machine_step(&machine) // csrw satp
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.regs[11], 0x22)
}

@(test)
a_store_after_a_load_still_marks_the_page_dirty :: proc(t: ^testing.T) {
	// The load remembers the page for loads only; the store misses, walks,
	// and sets D.
	machine := machine_with_tlb(rv.PTE_R | rv.PTE_W, {LD_A1_A0, SD_A1_A0})
	defer rv.machine_destroy(&machine)
	rv.machine_step(&machine)
	leaf, _ := rv.machine_load(&machine, LEAF, 8)
	testing.expect_value(t, leaf & (rv.PTE_A | rv.PTE_D), rv.PTE_A)
	rv.machine_step(&machine)
	leaf, _ = rv.machine_load(&machine, LEAF, 8)
	testing.expect_value(t, leaf & (rv.PTE_A | rv.PTE_D), rv.PTE_A | rv.PTE_D)
}

@(test)
entries_are_kept_per_privilege_and_kind :: proc(t: ^testing.T) {
	cpu: rv.Cpu
	// An empty TLB matches nothing, not even page 0.
	_, hit := rv.tlb_lookup(&cpu, 0, .Load, .User)
	testing.expect(t, !hit)
	// A supervisor's load entry: only a supervisor's loads use it.
	rv.tlb_insert(&cpu, DATA, .Load, .Supervisor, PAGE + 0x234)
	physical, found := rv.tlb_lookup(&cpu, DATA + 8, .Load, .Supervisor)
	testing.expect(t, found)
	testing.expect_value(t, physical, PAGE + 0x23c) // the page, and the new offset
	_, hit = rv.tlb_lookup(&cpu, DATA, .Load, .User)
	testing.expect(t, !hit)
	_, hit = rv.tlb_lookup(&cpu, DATA, .Store, .Supervisor)
	testing.expect(t, !hit)
	// Another page with the same low page bits takes the entry over.
	other := DATA + rv.TLB_SIZE * 4096
	rv.tlb_insert(&cpu, other, .Load, .Supervisor, PAGE2)
	_, hit = rv.tlb_lookup(&cpu, DATA, .Load, .Supervisor)
	testing.expect(t, !hit)
	rv.tlb_flush(&cpu)
	_, hit = rv.tlb_lookup(&cpu, other, .Load, .Supervisor)
	testing.expect(t, !hit)
}

@(test)
clearing_sum_empties_the_tlb :: proc(t: ^testing.T) {
	// A user page the kernel may read only with SUM: after csrc sstatus
	// takes SUM away, the next load faults instead of using the entry.
	machine := machine_with_tlb(rv.PTE_R | rv.PTE_U, {LD_A1_A0, CSRC_SSTATUS_A2, LD_A1_A0})
	defer rv.machine_destroy(&machine)
	machine.cpu.csr.mstatus |= rv.MSTATUS_SUM
	machine.cpu.regs[12] = rv.MSTATUS_SUM // a2
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.regs[11], 0x11)
	rv.machine_step(&machine)
	rv.machine_step(&machine)
	testing.expect_value(t, machine.cpu.csr.mcause, u64(rv.Trap_Cause.Load_Page_Fault))
}

@(test)
stepping_back_empties_the_tlb :: proc(t: ^testing.T) {
	// Undo clears the A bit the walk set; done again, the load must walk
	// again and set it again (a TLB hit would leave it clear).
	machine := machine_with_tlb(rv.PTE_R, {LD_A1_A0})
	defer rv.machine_destroy(&machine)
	rv.machine_step(&machine)
	testing.expect(t, rv.machine_step_back(&machine))
	leaf, _ := rv.machine_load(&machine, LEAF, 8)
	testing.expect_value(t, leaf & rv.PTE_A, 0)
	rv.machine_step(&machine)
	leaf, _ = rv.machine_load(&machine, LEAF, 8)
	testing.expect_value(t, leaf & rv.PTE_A, rv.PTE_A)
}
