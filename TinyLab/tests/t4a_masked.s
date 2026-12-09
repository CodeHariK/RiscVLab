# T4a: in kernel mode, SIE off holds an interrupt back: the timer is
# pending (sip.STIP) but nothing happens until SIE goes on; then it is
# taken at once.
# expect: s2=00000020
# expect: s3=00000000
# expect: stopped: timer interrupt at pc=
# expect: scause=80000005

        .text
        .globl _start
_start:
        csrw  stimecmp, zero    # time >= 0 always: the timer is pending from now on
        csrw  stimecmph, zero
        li    t0, 0x20
        csrw  sie, t0           # STIE on, but SIE still off
        li    t1, 50
1:      addi  t1, t1, -1        # 50 iterations: no interrupt
        bnez  t1, 1b
        csrr  s2, sip           # STIP pending: 0x20
        csrr  s3, scause        # no trap yet: 0
        csrsi sstatus, 2        # SIE on: taken right away (stvec 0: it stops)
        nop
