# T3e: iret ignores the low 2 bits of the saved pc (they read as 0), as
# RISC-V does with sepc when every instruction is 4 bytes. This handler
# adds 6 instead of 4 to skip the ecall: the program still goes on at
# the next instruction, not in the middle of one.
# expect: s2=00000001
# expect: s3=00000002
# expect: stopped: breakpoint

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        ecall
        li    s2, 1             # goes on here: (ecall + 6) with the low 2 bits cleared
        li    s3, 2
        csrw  stvec, zero
        ebreak

handler:
        lw    t0, 0(sp)
        addi  t0, t0, 6         # a mistake: not a multiple of 4
        sw    t0, 0(sp)
        sret
