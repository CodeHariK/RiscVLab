# T3a: the CSRs, read and written with RISC-V's CSR instructions: csrrw
# swaps, csrrs sets bits, csrrc clears them; the i forms take a constant.
# sstatus keeps only SIE (bit 1) and SUM (bit 18), satp only MODE and
# the page number (and, until paging is built in T5, a write that turns
# MODE on is ignored). An unknown CSR is illegal.
# expect: a0=80000100
# expect: a1=81000000
# expect: a2=00040002
# expect: a3=81000000
# expect: a4=00000012
# expect: a5=00000002
# expect: a6=00000007
# expect: s2=00000000
# expect: s3=003fffff
# expect: stopped: illegal instruction at pc=

        .text
        .globl _start
_start:
        li    t1, 0x80000100
        csrw  stvec, t1         # csrrw zero, stvec, t1
        csrr  a0, stvec         # csrrs a0, stvec, zero: read only: 0x80000100
        li    t1, 0x81000000
        csrw  sscratch, t1
        csrr  a1, sscratch      # 0x81000000

        li    t1, 0xffffffff
        csrw  sstatus, t1       # every bit...
        csrr  a2, sstatus       # ...but only SIE (bit 1) and SUM (bit 18): 0x40002
        csrrw a3, sscratch, zero  # swap: a3 = the old 0x81000000, sscratch = 0

        csrwi stval, 0x10       # a constant: stval = 0x10
        csrsi stval, 0x2        # set bit 1: 0x12
        csrr  a4, stval
        csrci stval, 0x10       # clear bit 4: 0x02
        csrr  a5, stval
        li    t1, 5
        csrw  scause, t1
        li    t1, 2
        csrs  scause, t1        # 5 | 2 = 7
        csrr  a6, scause
        csrr  s2, satp          # 0: paging off
        li    t1, 0x7fffffff
        csrw  satp, t1          # ASID bits 30..22 read 0: 0x003fffff
        li    t1, 0xffffffff
        csrw  satp, t1          # MODE on: ignored until T5 (no paging yet)
        csrr  s3, satp          # still 0x003fffff
        csrw  satp, zero        # paging off again

        csrw  stvec, zero       # no trap handler: the illegal instruction below stops the machine
        csrr  a7, 0x7c0         # no CSR 0x7c0: illegal instruction
        ebreak                  # not reached
