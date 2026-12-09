# T4a: the timer. stimecmp = time + 100, STIE on, SIE on: every 100
# instructions or so a timer interrupt (scause 0x80000005) stops the
# endless loop; the handler counts it, sets the next compare value and
# irets. After the 5th it stops the machine.
# expect: s2=00000005
# expect: s3=80000005
# expect: s4=00000120
# expect: s5=00000000
# expect: stopped: breakpoint

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        csrr  t0, time
        addi  t0, t0, 100
        csrw  stimecmp, t0      # the low half; stimecmph is still all ones,
        csrw  stimecmph, zero   # so no interrupt until both are set: time + 100
        li    t0, 0x20
        csrw  sie, t0           # STIE: the timer may interrupt
        csrsi sstatus, 2        # SIE: interrupts on
loop:   addi  a0, a0, 1         # busy forever: only the timer gets us out
        j     loop

handler:
        csrr  t0, scause
        la    t1, count
        lw    t2, 0(t1)
        addi  t2, t2, 1
        sw    t2, 0(t1)         # one more tick
        li    t3, 5
        beq   t2, t3, done
        csrr  t0, time
        addi  t0, t0, 100
        csrw  stimecmp, t0      # the next tick (stimecmph is 0 already): this also ends this one
        sret                    # back to the loop

done:   mv    s2, t2            # 5 ticks
        mv    s3, t0            # scause: 0x80000005, timer interrupt
        lw    s4, 128(sp)       # status: SPIE (SIE was on) | SPP (from kernel mode)
        csrr  s5, sip           # the tick is still pending (nobody moved stimecmp)...
        li    t0, -1
        csrw  stimecmp, t0      # ...until now: all ones, and sip is clear again
        csrr  s5, sip           # 0
        csrw  stvec, zero
        ebreak

        .data
count:  .word 0
