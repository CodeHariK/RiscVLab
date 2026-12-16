# T5a, one idea at a time (4): a store to a page that may only be read:
# a store page fault, scause 15. (Loading from it works.)
# expect: s2=00000000
# expect: stopped: store page fault at pc=
# expect: scause=0000000f stval=40000000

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
        lw    s2, 0(t0)         # R: reading is fine
        sw    s2, 0(t0)         # no W: store page fault
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x100*4
        .word (0x80101000 >> 2) | V
        .org  root + 0x200*4
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
level0:
        .word (0x80102000 >> 2) | V|R       # read only
        .org  level0 + 4096
page:
        .org  page + 4096
