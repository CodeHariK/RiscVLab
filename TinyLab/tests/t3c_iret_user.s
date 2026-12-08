# T3c: iret in user mode is an illegal instruction. (The frame's SPP bit
# 0 means "back to user mode": here the first iret goes to user mode,
# where the next iret is illegal.)
# expect: stopped: illegal instruction at pc=
# expect: scause=00000002 stval=10200073 mode=user

        .text
        .globl _start
_start:
        addi  sp, sp, -144      # a frame by hand: pc = user_code, status 0 (user mode, SIE off)
        la    t0, user_code
        sw    t0, 0(sp)
        addi  t1, sp, 144
        sw    t1, 8(sp)         # sp after iret: the top of RAM again
        sw    zero, 128(sp)
        sret                    # iret: to user_code, in user mode

user_code:
        sret                    # user mode can't iret: illegal (stvec 0: it stops)
