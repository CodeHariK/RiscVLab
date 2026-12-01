package kernel

// The physical memory layout: xv6's kernel/memlayout.h. QEMU's virt board,
// and the emulator, which copies it (docs: memory-map):
//
//   0x02000000  CLINT (the timer; machine mode's)
//   0x0C000000  PLIC (device interrupts)
//   0x10000000  UART0
//   0x10001000  virtio disk
//   0x80000000  RAM: the kernel is loaded here (-kernel), then its data,
//               then the free pages kalloc hands out, up to PHYSTOP
//
// The kernel maps all of these at the same virtual addresses (vm.odin):
// it runs with paging on but sees memory as it is.

VIRTIO0 :: uintptr(0x1000_1000)
UART0_IRQ :: 10
VIRTIO0_IRQ :: 1

CLINT_BASE :: uintptr(0x0200_0000)

PLIC :: uintptr(0x0c00_0000)

KERNBASE :: uintptr(0x8000_0000)
PHYSTOP :: KERNBASE + 128 * 1024 * 1024 // the RAM the kernel uses: 128 MiB

// The top of virtual memory, for user processes (O6): the trampoline page,
// then each process's trapframe and kernel stack below it.
TRAMPOLINE :: MAXVA - PGSIZE
TRAPFRAME :: TRAMPOLINE - PGSIZE

// Process `p`'s kernel stack, high in the kernel's address space, each
// with an unmapped guard page below it: a stack that overflows faults
// instead of running into the next one.
kstack :: #force_inline proc "contextless" (p: int) -> uintptr {
	return TRAMPOLINE - uintptr(p + 1) * 2 * PGSIZE
}
