# T2d: a store to a device offset with no register is a fault too.
# expect: stopped: store fault at pc=80000008 after 3 steps (address f0002010)

        .text
        .globl _start
_start:
        li    t0, 0xF0002010    # in the UART's range, but no register at 0x10
        sw    zero, 0(t0)
        ebreak
