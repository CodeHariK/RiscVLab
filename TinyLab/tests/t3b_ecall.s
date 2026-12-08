# T3b: ecall traps on purpose; in kernel mode its scause is 9 (from user
# mode, 8: T3d). The frame's pc is the ecall itself.
# expect: s2=00000009
# expect: s3=8000000c
# expect: stopped: breakpoint

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        ecall                   # at 0x8000000c (la is two instructions)

handler:
        csrr  s2, scause        # 9: ecall from kernel mode
        lw    s3, 0(sp)         # the ecall's pc
        csrw  stvec, zero
        ebreak
