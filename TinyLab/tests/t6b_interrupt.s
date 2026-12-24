# T6b (1): the disk interrupts. With the disk enabled in the interrupt
# controller (ENABLE bit 1), SEIE and SIE on, the program starts a read
# and waits (wfi): time jumps to when the disk finishes, DONE comes on,
# and with it the disk's PENDING bit: a device interrupt (scause
# 80000009). The handler sees PENDING = 2 (the disk), ACKs (PENDING
# back to 0) and irets; the block is in RAM. (The handler's results go
# into the frame's s2 and s4, so iret restores them.)
# args: --disk build/tests/disk.img --trace
# expect: wfi: time +
# expect: s2=00000002
# expect: s3=636f6c62
# expect: s4=00000000
# expect: s5=80000009
# expect: stopped: breakpoint

        .equ  INTC, 0xF0001000  # the interrupt controller
        .equ  PENDING, 0x00
        .equ  ENABLE, 0x04
        .equ  DISK, 0xF0003000
        .equ  BLOCK, 0x00
        .equ  ADDR, 0x04
        .equ  COMMAND, 0x08
        .equ  ACK, 0x10

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        li    s0, DISK
        li    s1, INTC
        li    t0, 2
        sw    t0, ENABLE(s1)    # the disk may interrupt
        li    t0, 1 << 9
        csrs  sie, t0           # SEIE: device interrupts
        csrsi sstatus, 2        # SIE: interrupts on in kernel mode
        li    t0, 1
        sw    t0, BLOCK(s0)
        li    t1, 0x80010000
        sw    t1, ADDR(s0)
        sw    t0, COMMAND(s0)   # read block 1
        wfi                     # wait: time jumps to the disk's DONE
        lw    s3, 0(t1)         # back from the handler: "bloc"
        ebreak

handler:
        csrr  t0, scause
        li    t2, 0x80000009    # a device interrupt
        bne   t0, t2, stop
        sw    t0, 84(sp)        # -> s5: the cause
        lw    t0, PENDING(s1)
        sw    t0, 72(sp)        # -> s2: 2, the disk
        sw    zero, ACK(s0)     # dealt with: DONE off
        lw    t0, PENDING(s1)
        sw    t0, 80(sp)        # -> s4: 0
        sret                    # back after the wfi
stop:
        csrw  stvec, zero
        ebreak
