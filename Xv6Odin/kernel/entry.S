        # The first instructions: the emulator (like qemu -kernel) loads the
        # kernel at 0x80000000, and each hart starts there, in machine mode.
        # kernel.ld puts this section first, at 0x80000000.
        #
        # The same as xv6's kernel/entry.S: set up a stack, one 4096-byte
        # stack per hart in stack0, and call start (start.odin). Odin code
        # needs a stack before it can run at all.
        #
        #   sp = stack0 + (hartid + 1) * 4096      (stacks grow down)
.section .text.entry
.global _entry
_entry:
        la sp, stack0
        li a0, 1024*4
        csrr a1, mhartid
        addi a1, a1, 1
        mul a0, a0, a1
        add sp, sp, a0
        call start
spin:
        j spin

        # The stacks. (xv6 declares stack0 in start.c; here it is assembly,
        # which can say its alignment plainly: 16, as the ABI wants for sp.)
.section .bss
.balign 16
.global stack0
stack0:
        .space 4096 * 8     # NCPU (param.odin) stacks
