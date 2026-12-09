# T4a: time counts instructions. User mode may read it (rdtime), but no
# mode may write it: a write is illegal.
# expect: s2=00000001
# expect: s3=00000003
# expect: s4=00000000
# expect: s5=0000000e
# expect: stopped: illegal instruction at pc=
# expect: stval=c0101073 mode=user

        .text
        .globl _start
_start:
        csrr  s2, time          # the 1st instruction: time = 1
        nop
        csrr  s3, time          # the 3rd: 3
        csrr  s4, timeh         # the high half: 0
        addi  sp, sp, -144      # into user mode
        la    t0, user
        sw    t0, 0(sp)
        sw    zero, 128(sp)
        sw    s2, 72(sp)        # iret loads every register from the frame:
        sw    s3, 76(sp)        # keep s2..s4 (slots 18..20) as they are
        sw    s4, 80(sp)
        sret

user:   rdtime s5               # csrr s5, time: allowed in user mode (the 14th instruction)
        csrw  time, zero        # read-only: illegal (stvec 0: it stops)
