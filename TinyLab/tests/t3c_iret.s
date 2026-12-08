# T3c: iret. A handler that returns: it skips the instruction that
# trapped (frame pc + 4), doubles the saved a0 (as a system call returns
# a result), scribbles on registers, and irets. The program goes on with
# every register as it was (but a0) and interrupts on again.
# expect: s3=0000000a
# expect: a0=00000014
# expect: s1=00000011
# expect: s2=00000022
# expect: t3=00000033
# expect: a1=00000044
# expect: s4=00000002
# expect: s5=00000001
# expect: sp=82000000
# expect: stopped: breakpoint

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        li    s1, 0x11          # values the handler overwrites, and iret restores
        li    s2, 0x22
        li    t3, 0x33
        li    a1, 0x44
        csrsi sstatus, 2        # interrupts on (SIE); the trap turns them off, iret back on
        li    a0, 5
        ecall                   # "system call": the handler doubles a0
        mv    s3, a0            # 10
        .word 0                 # an illegal instruction: the handler skips it too (a0: 20)
        csrr  s4, sstatus       # SIE is on again: 2
        li    s5, 1             # got here
        csrw  stvec, zero
        ebreak

handler:                        # sp = a0 = the trap frame
        lw    t0, 0(sp)         # the pc that trapped...
        addi  t0, t0, 4
        sw    t0, 0(sp)         # ...+ 4: go on after it
        lw    t1, 40(sp)        # the saved a0 (slot 10, 4 * 10)
        add   t1, t1, t1
        sw    t1, 40(sp)        # doubled: iret loads it into a0
        li    s1, 0xdead        # scribble: iret puts them back
        li    s2, 0xdead
        li    t3, 0xdead
        li    a1, 0xdead
        sret                    # iret
