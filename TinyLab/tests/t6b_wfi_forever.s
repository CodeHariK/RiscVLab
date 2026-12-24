# T6b (2): wfi with the disk's interrupt enabled but no command running:
# nothing can finish, so nothing can come. The machine stops.
# expect: stopped: wfi with nothing left that could wake it

        .equ  INTC, 0xF0001000
        .equ  ENABLE, 0x04

        .text
        .globl _start
_start:
        li    t0, INTC
        li    t1, 2
        sw    t1, ENABLE(t0)    # the disk may interrupt
        li    t0, 1 << 9
        csrs  sie, t0           # SEIE
        wfi                     # but the disk is idle: wait for ever
        ebreak
