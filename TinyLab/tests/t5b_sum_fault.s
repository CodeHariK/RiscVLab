# T5b (3): the kernel touching a user page. 0x00400000.. is a user
# megapage (U). Kernel mode may read or write a user page only while
# sstatus.SUM is set; it isn't, so this load is a load page fault. (No
# handler: the machine stops there.)
# expect: stopped: load page fault at pc=
# expect: scause=0000000d stval=00400000

        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run as code
        .equ  U, 0x10           # a user page

        .text
        .globl _start
_start:
        li    t0, 0x80080100
        csrw  satp, t0
        sfence.vma
        li    t0, 0x00400000
        lw    t1, 0(t0)         # a user page, SUM 0: load page fault
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x001*4    # entry 1: a user megapage -> 0x80400000
        .word (0x80400000 >> 2) | V|R|W|U
        .org  root + 0x200*4    # the kernel's code (no U)
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
