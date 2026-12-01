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
