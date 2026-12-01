package kernel

import "base:intrinsics"

// The PLIC, the platform-level interrupt controller (docs: plic): xv6's
// kernel/plic.c. It gathers the devices' interrupt lines (the UART's is
// source 10, the disk's 1) and tells each hart's supervisor mode about
// them; a handler asks it which device it was (claim) and says when it is
// done (complete).

// Its registers (4 bytes each), for hart `hart`'s supervisor mode
// (context 2 * hart + 1, as on QEMU's virt board).
plic_priority :: #force_inline proc "contextless" (irq: int) -> ^u32 {
	return (^u32)(PLIC + uintptr(irq) * 4)
}
plic_senable :: #force_inline proc "contextless" (hart: int) -> ^u32 {
	return (^u32)(PLIC + 0x2080 + uintptr(hart) * 0x100)
}
plic_spriority :: #force_inline proc "contextless" (hart: int) -> ^u32 {
	return (^u32)(PLIC + 0x20_1000 + uintptr(hart) * 0x2000)
}
plic_sclaim :: #force_inline proc "contextless" (hart: int) -> ^u32 {
	return (^u32)(PLIC + 0x20_1004 + uintptr(hart) * 0x2000)
}

// The devices' priorities: anything above 0 (0 never interrupts).
plicinit :: proc "contextless" () {
	intrinsics.volatile_store(plic_priority(UART0_IRQ), 1)
	intrinsics.volatile_store(plic_priority(VIRTIO0_IRQ), 1)
}

// This hart's supervisor mode wants the UART and the disk, at any
// priority above 0.
plicinithart :: proc "contextless" () {
	hart := cpuid()
	intrinsics.volatile_store(plic_senable(hart), (1 << UART0_IRQ) | (1 << VIRTIO0_IRQ))
	intrinsics.volatile_store(plic_spriority(hart), 0)
}

// Which device interrupted (0: none): it is now being handled.
plic_claim :: proc "contextless" () -> int {
	return int(intrinsics.volatile_load(plic_sclaim(cpuid())))
}

// The device `irq` was handled: it may interrupt again.
plic_complete :: proc "contextless" (irq: int) {
	intrinsics.volatile_store(plic_sclaim(cpuid()), u32(irq))
}
