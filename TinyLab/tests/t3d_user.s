# T3d: a round trip through user mode. The kernel irets into user mode
# (a frame it builds by hand, SPP 0); the user program's ecall traps as
# scause 8, on the kernel stack sscratch holds; the handler returns a
# result and irets back. Then the user program tries a CSR: illegal in
# user mode, so the handler stops the machine.
# expect: s2=0000000e
# expect: s3=81800000
# expect: s4=80ffff70
# expect: s5=00000020
# expect: s6=81800000
# expect: s7=00000002
# expect: s8=100022f3
# expect: stopped: breakpoint
# expect: mode=kernel

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        li    t0, 0x81000000
        csrw  sscratch, t0      # the kernel stack a trap from user mode switches to

        # Into user mode, the way TinyOS starts a program: a frame that says
        # "pc = user, sp = the user's stack, user mode (SPP 0), SIE on (SPIE)", then iret.
        addi  sp, sp, -144
        la    t0, user
        sw    t0, 0(sp)
        li    t1, 0x81800000
        sw    t1, 8(sp)         # the user program's sp
        li    t1, 0x20
        sw    t1, 128(sp)       # status: SPIE, SPP 0
        sret                    # iret: now in user mode, at `user`

user:
        li    a0, 7
        ecall                   # a system call: scause 8; the kernel doubles a0
        mv    s2, a0            # 14
        mv    s3, sp            # the user's sp, unchanged: 0x81800000
        csrr  t0, sstatus       # the CSRs are the kernel's: illegal in user mode

handler:                        # kernel mode; sp = a0 = the frame
        csrr  t0, scause
        li    t1, 8
        bne   t0, t1, other
        # What the kernel sees, kept in memory (iret will restore every
        # register, so s registers set here wouldn't survive):
        la    t2, seen
        sw    sp, 0(t2)         # the frame is on the sscratch stack: 0x81000000 - 144
        lw    t1, 128(sp)
        sw    t1, 4(t2)         # status: SPIE (SIE was on in user mode), SPP 0 (from user mode)
        lw    t1, 8(sp)
        sw    t1, 8(t2)         # the user's sp, saved
        lw    t0, 0(sp)
        addi  t0, t0, 4
        sw    t0, 0(sp)         # back after the ecall
        lw    t1, 40(sp)
        add   t1, t1, t1
        sw    t1, 40(sp)        # the result: a0 doubled
        sret                    # iret: back to user mode (SPP 0)

other:
        mv    s7, t0            # scause 2: illegal instruction
        csrr  s8, stval         # its bits: csrrs t0, sstatus, zero
        la    t2, seen          # what the ecall's trap saw
        lw    s4, 0(t2)
        lw    s5, 4(t2)
        lw    s6, 8(t2)
        csrw  stvec, zero
        ebreak                  # stops, in kernel mode

        .data
seen:   .word 0, 0, 0
