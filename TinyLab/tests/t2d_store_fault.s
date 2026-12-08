# T2d: a store to a device offset with no register is a store access
# fault (scause 7).
# expect: stopped: store access fault at pc=80000008 after 3 steps
# expect: scause=00000007 stval=f0002010

        .text
        .globl _start
_start:
        li    t0, 0xF0002010    # in the UART's range, but no register at 0x10
        sw    zero, 0(t0)
        ebreak
