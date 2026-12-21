# T5c (6): iret reads its frame through the page table, like a kernel
# load. sp is 0x40000000, which nothing maps: a load page fault, stval
# the frame's address, and nothing changes. (No handler: it stops.)
# expect: stopped: load page fault at pc=
# expect: scause=0000000d stval=40000000

        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run as code
        .equ  U, 0x10           # a user page
        .equ  A, 0x40           # accessed (the CPU sets it)
        .equ  D, 0x80           # dirty (the CPU sets it)

        .text
        .globl _start
_start:
        li    t0, 0x80080100
        csrw  satp, t0
        sfence.vma
        li    sp, 0x40000000
        sret                    # iret: the frame at 0x40000000 isn't mapped
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x200*4
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
