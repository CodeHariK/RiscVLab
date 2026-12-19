# T5b (4): the same, with sstatus.SUM set (bit 18): now the kernel may
# read and write the user page. It stores through the user's address
# and reads the word back at the physical one (RAM's second 4 MB is also
# mapped to itself, for the kernel).
# expect: s2=00000055
# expect: stopped: breakpoint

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
        li    t0, 1 << 18
        csrs  sstatus, t0       # SUM on: user pages are open to the kernel
        li    t0, 0x00400000
        li    t1, 0x55
        sw    t1, 0(t0)         # a user page: allowed now
        li    t2, 0x80400000
        lw    s2, 0(t2)         # the same word by its physical address: 0x55
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x001*4    # entry 1: a user megapage -> 0x80400000
        .word (0x80400000 >> 2) | V|R|W|U
        .org  root + 0x200*4    # the kernel's code (no U)
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 0x201*4    # RAM's second 4 MB to itself (no U)
        .word (0x80400000 >> 2) | V|R|W
        .org  root + 4096
