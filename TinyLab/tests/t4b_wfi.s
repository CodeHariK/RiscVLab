# T4b: wfi. The loop waits for the timer instead of spinning: 5 ticks
# 100000 time units apart take a few dozen instructions, because while
# the CPU waits, time jumps to the next tick.
# expect: s2=00000005
# expect: s3=80000005
# expect: stopped: breakpoint
# expect: s4=0007a12b
# expect: after 93 steps

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        li    t0, 100000
        csrw  stimecmp, t0      # the first tick at time 100000
        csrw  stimecmph, zero
        li    t0, 0x20
        csrw  sie, t0
        csrsi sstatus, 2
loop:   wfi                     # sleep until an interrupt
        j     loop

handler:
        csrr  t0, scause
        la    t1, count
        lw    t2, 0(t1)
        addi  t2, t2, 1
        sw    t2, 0(t1)
        li    t3, 5
        beq   t2, t3, done
        csrr  t0, stimecmp
        li    t4, 100000
        add   t0, t0, t4
        csrw  stimecmp, t0      # the next tick, 100000 later
        sret

done:   mv    s2, t2            # 5
        mv    s3, t0            # 0x80000005
        csrr  s4, time          # 500011 (0x7a12b): time went past 500000, but only 93 steps ran
        csrw  stvec, zero
        ebreak

        .data
count:  .word 0
