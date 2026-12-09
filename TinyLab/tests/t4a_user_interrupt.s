# T4a: in user mode an enabled interrupt is taken whatever SIE says: user
# mode can't turn the kernel's interrupts off. The frame says it came from
# user mode (SPP 0), with SIE off before (SPIE 0).
# expect: s2=80000005
# expect: s3=00000000
# expect: stopped: breakpoint

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        li    t0, 0x81000000
        csrw  sscratch, t0
        csrr  t0, time
        addi  t0, t0, 50
        csrw  stimecmp, t0
        csrw  stimecmph, zero
        li    t0, 0x20
        csrw  sie, t0           # STIE on; SIE stays off
        addi  sp, sp, -144      # into user mode with SIE off (SPIE 0)
        la    t0, user
        sw    t0, 0(sp)
        sw    zero, 128(sp)
        sret

user:   j     user              # spins in user mode until the timer

handler:
        csrr  s2, scause        # 0x80000005: taken although SIE was off
        lw    s3, 128(sp)       # status: SPIE 0, SPP 0 (from user mode, SIE off)
        csrw  stvec, zero
        ebreak
