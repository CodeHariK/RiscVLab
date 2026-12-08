# T3b: a trap. An illegal instruction with stvec set: the CPU pushes the
# trap frame on the kernel stack (sp - 144), sets sp and a0 to it, turns
# interrupts off and jumps to the handler, which looks at what it got.
# expect: s2=00000002
# expect: s3=00000000
# expect: s4=81ffff70
# expect: s5=81ffff70
# expect: s6=80000020
# expect: s7=00001111
# expect: s8=82000000
# expect: s9=00000120
# expect: s10=00000000
# expect: stopped: breakpoint

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0         # traps go to `handler` from now on
        li    a1, 0x1111        # a value to find in the frame
        csrsi sstatus, 2        # interrupts on (SIE): the trap turns them off
        nop
        nop
bad:    .word 0                 # all zeros: an illegal instruction (at 0x80000020)
        li    a1, 0x2222        # not reached: the handler doesn't return (iret: T3c)

handler:
        csrr  s2, scause        # 2: illegal instruction
        csrr  s3, stval         # its bits: 0
        mv    s4, sp            # sp: the frame, top of RAM - 144
        mv    s5, a0            # a0: the frame too
        lw    s6, 0(sp)         # the frame's slot 0: the pc that trapped
        lw    s7, 44(sp)        # slot 11 (4 * 11): a1 as it was
        lw    s8, 8(sp)         # slot 2: sp as it was, the top of RAM
        lw    s9, 128(sp)       # the status word: SPIE (0x20, SIE was on) | SPP (0x100, from kernel mode)
        csrr  s10, sstatus      # SIE is off now: 0
        csrw  stvec, zero       # no handler: so the ebreak below stops the machine
        ebreak
