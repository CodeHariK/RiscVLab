# T3e: a trap inside a handler. An illegal instruction runs the handler,
# which makes a second trap itself (ecall): from kernel mode, so its
# frame goes on the same stack, just below the first. The inner handler
# returns (iret pops its frame), then the outer one (iret pops the
# first), newest first, like nested calls. iret restores every register,
# so the handlers keep what they saw in memory (seen).
# expect: s2=00000002
# expect: s3=00000009
# expect: s4=81ffff70
# expect: s5=81fffee0
# expect: s6=00000001
# expect: sp=82000000
# expect: stopped: breakpoint

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        .word 0                 # illegal instruction: the first trap
        li    s6, 1             # back here after both irets
        la    t2, seen
        lw    s2, 0(t2)         # the outer trap's cause: 2, illegal instruction
        lw    s3, 4(t2)         # the inner one's: 9, ecall from kernel mode
        lw    s4, 8(t2)         # the outer frame: the top of RAM - 144
        lw    s5, 12(t2)        # the inner frame: 144 below the outer one
        csrw  stvec, zero
        ebreak

handler:                        # sp = a0 = this trap's frame
        csrr  t0, scause
        li    t1, 2
        bne   t0, t1, inner
        la    t2, seen          # the outer trap
        sw    t0, 0(t2)
        sw    sp, 8(t2)
        ecall                   # a trap inside the handler
        lw    t0, 0(sp)         # back: skip the illegal instruction (frame pc + 4)
        addi  t0, t0, 4
        sw    t0, 0(sp)
        sret                    # iret: pops the outer frame
inner:
        la    t2, seen          # the inner trap
        sw    t0, 4(t2)
        sw    sp, 12(t2)
        lw    t0, 0(sp)         # skip the ecall
        addi  t0, t0, 4
        sw    t0, 0(sp)
        sret                    # iret: pops the inner frame, back to the outer handler

        .data
seen:   .word 0, 0, 0, 0
