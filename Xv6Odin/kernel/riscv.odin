package kernel

// The hart's registers and bits xv6 uses: xv6's kernel/riscv.h. The
// procedures are in riscv.S (a CSR instruction names its register in its
// encoding, so each register gets its own little function).

// mstatus: machine status.
MSTATUS_MPP_MASK :: u64(3) << 11 // the mode mret goes to
MSTATUS_MPP_M :: u64(3) << 11
MSTATUS_MPP_S :: u64(1) << 11
MSTATUS_MPP_U :: u64(0) << 11

// sstatus: supervisor status (mstatus's supervisor fields).
SSTATUS_SPP :: u64(1) << 8 // previous mode: 1 supervisor, 0 user
SSTATUS_SPIE :: u64(1) << 5 // supervisor interrupts enabled before the trap
SSTATUS_SIE :: u64(1) << 1 // supervisor interrupts enabled

// sie: supervisor interrupt enable.
SIE_SEIE :: u64(1) << 9 // external (the PLIC)
SIE_STIE :: u64(1) << 5 // timer
SIE_SSIE :: u64(1) << 1 // software

// menvcfg: machine environment configuration.
MENVCFG_STCE :: u64(1) << 63 // stimecmp on (Sstc)
MENVCFG_ADUE :: u64(1) << 61 // the hart sets page-table A and D bits

// ------------------------------------------------------------ paging (Sv39)

PGSIZE :: 4096 // bytes per page
PGSHIFT :: 12 // bits of offset within a page

pgroundup :: #force_inline proc "contextless" (size: uintptr) -> uintptr {
	return (size + PGSIZE - 1) & ~uintptr(PGSIZE - 1)
}
pgrounddown :: #force_inline proc "contextless" (address: uintptr) -> uintptr {
	return address & ~uintptr(PGSIZE - 1)
}

// A page-table entry's bits (docs: pte).
PTE_V :: u64(1) << 0 // valid
PTE_R :: u64(1) << 1
PTE_W :: u64(1) << 2
PTE_X :: u64(1) << 3
PTE_U :: u64(1) << 4 // user mode may use it

Pte :: u64 // a page-table entry
Pagetable :: ^[512]Pte // a page-table page: 512 entries

// A physical address into an entry (its page number at bit 10), and back.
pa2pte :: #force_inline proc "contextless" (pa: uintptr) -> Pte {
	return (u64(pa) >> 12) << 10
}
pte2pa :: #force_inline proc "contextless" (pte: Pte) -> uintptr {
	return uintptr((pte >> 10) << 12)
}
pte_flags :: #force_inline proc "contextless" (pte: Pte) -> u64 {
	return pte & 0x3ff
}

// Which entry of a level's table a virtual address uses: 9 bits each.
PXMASK :: 0x1ff
pxshift :: #force_inline proc "contextless" (level: uint) -> uint {
	return PGSHIFT + 9 * level
}
px :: #force_inline proc "contextless" (level: uint, va: uintptr) -> uintptr {
	return (va >> pxshift(level)) & PXMASK
}

// One bit less than Sv39 allows: then no address needs bits 63..39 made
// copies of bit 38 (which the hardware checks).
MAXVA :: uintptr(1) << (9 + 9 + 9 + 12 - 1)

// satp's value for a page table: Sv39 mode, and the root's page number.
SATP_SV39 :: u64(8) << 60
make_satp :: #force_inline proc "contextless" (pagetable: Pagetable) -> u64 {
	return SATP_SV39 | (u64(uintptr(pagetable)) >> 12)
}

foreign {
	r_mhartid :: proc "c" () -> u64 ---
	r_mstatus :: proc "c" () -> u64 ---
	w_mstatus :: proc "c" (x: u64) ---
	w_mepc :: proc "c" (x: u64) ---
	w_medeleg :: proc "c" (x: u64) ---
	w_mideleg :: proc "c" (x: u64) ---
	w_pmpaddr0 :: proc "c" (x: u64) ---
	w_pmpcfg0 :: proc "c" (x: u64) ---
	r_menvcfg :: proc "c" () -> u64 ---
	w_menvcfg :: proc "c" (x: u64) ---
	r_mcounteren :: proc "c" () -> u64 ---
	w_mcounteren :: proc "c" (x: u64) ---

	r_sstatus :: proc "c" () -> u64 ---
	w_sstatus :: proc "c" (x: u64) ---
	r_sie :: proc "c" () -> u64 ---
	w_sie :: proc "c" (x: u64) ---
	w_satp :: proc "c" (x: u64) ---
	r_satp :: proc "c" () -> u64 ---
	w_stvec :: proc "c" (x: u64) ---
	r_sepc :: proc "c" () -> u64 ---
	w_sepc :: proc "c" (x: u64) ---
	r_scause :: proc "c" () -> u64 ---
	r_stval :: proc "c" () -> u64 ---
	wfi :: proc "c" () ---
	sfence_vma :: proc "c" () ---
	io_fence :: proc "c" () ---
	w_stimecmp :: proc "c" (x: u64) ---
	r_time :: proc "c" () -> u64 ---

	rc_sstatus :: proc "c" (bits: u64) -> u64 ---
	intr_on :: proc "c" () ---
	intr_off :: proc "c" () ---

	r_tp :: proc "c" () -> u64 ---
	w_tp :: proc "c" (x: u64) ---
	mret :: proc "c" () ---
}

// Are supervisor interrupts on?
intr_get :: proc "contextless" () -> bool {
	return r_sstatus() & SSTATUS_SIE != 0
}
