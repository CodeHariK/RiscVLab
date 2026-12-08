# T3b: a load from nowhere traps with scause 5 and the address in stval.
# expect: s2=00000005
# expect: s3=00000040
# expect: stopped: breakpoint

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        lw    a0, 0x40(zero)    # address 0x40: no RAM, no device

handler:
        csrr  s2, scause        # 5: load access fault
        csrr  s3, stval         # the address: 0x40
        csrw  stvec, zero
        ebreak
