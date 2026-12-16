# T5a, one idea at a time (3): a load from an address the page table
# doesn't map: a load page fault, scause 13, the virtual address in
# stval. (No handler, stvec 0: the machine stops there.)
# expect: stopped: load page fault at pc=
# expect: scause=0000000d stval=40000000

        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run as code

        .text
        .globl _start
_start:
        li    t0, 0x80080100
        csrw  satp, t0
        sfence.vma
        li    t0, 0x40000000
        lw    t1, 0(t0)         # entry 0x100 is empty (no V): load page fault
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x200*4    # only RAM's first 4 MB is mapped (to itself)
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
