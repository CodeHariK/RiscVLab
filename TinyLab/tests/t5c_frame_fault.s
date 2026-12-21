# T5c (5): a trap whose frame would go on a page the table doesn't map.
# The kernel's sp is 0x40001000, but nothing is mapped there: the CPU
# can't push the frame, so it can't take the trap, and the machine
# stops. (It checks the whole frame first: nothing is written.)
# expect: stopped: a trap's frame couldn't be written
# expect: sp=40001000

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
        la    t0, handler
        csrw  stvec, t0
        li    t0, 0x80080100
        csrw  satp, t0
        sfence.vma
        li    sp, 0x40001000    # a stack where nothing is mapped
        ecall                   # the frame can't be written: stop
handler:
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x200*4    # only the code
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
