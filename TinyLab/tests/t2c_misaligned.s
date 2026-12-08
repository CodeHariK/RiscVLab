# T2c: a jump to an address that isn't a multiple of 4 is a trap
# (scause 0, stval the target; with no handler, stvec 0, it stops the
# machine), and the link register isn't written.
# expect: stopped: instruction address misaligned at pc=8000000c after 4 steps
# expect: scause=00000000 stval=80000012
# expect: ra=00000000

        .text
        .globl _start
_start:
        la    t0, target        # auipc + addi
        addi  t0, t0, 2         # target + 2: not a multiple of 4
        jalr  ra, 0(t0)         # stops here; ra stays 0
target: ebreak
