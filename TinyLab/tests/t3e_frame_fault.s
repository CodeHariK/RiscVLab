# T3e: a trap whose frame doesn't fit in RAM stops the machine, and writes
# none of it. sp is 16 bytes past the top of RAM, so the frame would
# start inside RAM (at 81ffff80) and end outside it: the word already at
# 81ffff80 is still there afterwards.
# args: --peek 81ffff80
# expect: stopped: a trap's frame couldn't be written
# expect: mem[81ffff80]=11111111

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        li    t1, 0x81ffff80    # where the frame would start
        li    t2, 0x11111111
        sw    t2, 0(t1)
        li    sp, 0x82000010    # 16 bytes past the top of RAM
        .word 0                 # illegal instruction: a trap, with no room for its frame

handler:
        ebreak                  # not reached
