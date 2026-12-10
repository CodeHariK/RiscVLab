# T4c: typed input by interrupt. The UART interrupts while a typed byte
# waits (CONTROL bit 0); the interrupt controller passes it on as SEIP
# (ENABLE bit 0); with SEIE and SIE on, the CPU takes it (scause
# 0x80000009). The handler reads every waiting byte and echoes it in
# capitals; between interrupts the program sleeps in wfi. When the input
# is used up nothing can wake it again, and the machine stops.
# args: --input tinylab
# expect: TINYLAB
# expect: stopped: wfi with nothing left that could wake it

        .equ  INTC, 0xF0001000
        .equ  UART, 0xF0002000

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        li    t0, UART
        li    t1, 1
        sw    t1, 8(t0)         # UART CONTROL: interrupt while a typed byte waits
        li    t0, INTC
        sw    t1, 4(t0)         # interrupt controller ENABLE: the UART (bit 0)
        li    t0, 0x200
        csrw  sie, t0           # SEIE: device interrupts may happen
        csrsi sstatus, 2        # SIE: interrupts on
loop:   wfi
        j     loop

handler:
        csrr  t0, scause
        li    t1, 0x80000009
        bne   t0, t1, bad       # only device interrupts are expected
        li    t0, INTC
        lw    t1, 0(t0)         # PENDING: which device? (bit 0: the UART)
        andi  t1, t1, 1
        beqz  t1, bad
        li    t0, UART
next:   lw    t1, 4(t0)         # STATUS bit 0: a byte waiting?
        andi  t1, t1, 1
        beqz  t1, out           # none left: reading them all ended the interrupt
        lw    t2, 0(t0)         # DATA: the byte
        li    t3, 'a'
        blt   t2, t3, 1f
        li    t3, 'z'
        bgt   t2, t3, 1f
        addi  t2, t2, -32       # a..z -> A..Z
1:      sw    t2, 0(t0)         # echo it
        j     next
out:    li    t2, '\n'
        sw    t2, 0(t0)
        sret

bad:    csrw  stvec, zero
        ebreak
