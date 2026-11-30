# Lesson 30: A key press, through the PLIC
# Two bytes are typed, "hi". The UART raises its interrupt line, the PLIC passes it to the kernel as a supervisor external interrupt, and the kernel claims it, reads the bytes, echoes them and completes it: how xv6's console gets the keyboard.
# Expect: exit 5
# Expect output: hi
# Input: hi
# Docs: plic, uart, interrupt, mideleg, sie, sstatus
#
# Lesson 26 sent the kernel an interrupt by hand (machine mode set SSIP).
# Real devices go through the PLIC, which gathers every device's line
# and tells each hart's mode about the one it should handle:
#
#   UART: bytes waiting, IER bit 0 on  ->  its line (PLIC source 10) is high
#   PLIC: source 10 pending, enabled for context 1 (hart 0, supervisor
#         mode), priority 1 > threshold 0     ->  mip.SEIP = 1
#   hart: SEIP delegated (mideleg bit 9), sie.SEIE and sstatus.SIE on
#         ->  trap to stvec, scause = 0x8000000000000009
#   kernel: claim (lw from claim[1])  -> 10, now in service: SEIP = 0
#           read RBR while LSR says a byte waits: 'h', 'i'  (the UART's
#           line drops once it is empty)
#           complete (sw 10 to claim[1])  -> source 10 may interrupt again
#           sret: back to whatever was interrupted
#
# The same steps in xv6: plicinit sets source 10's priority, plicinithart
# enables it for the supervisor context with threshold 0, uartinit sets
# IER; on the trap, devintr claims, calls uartintr (which reads the bytes
# and hands each to the console, which echoes it), and completes.
#
# Both bytes are waiting before the kernel allows interrupts, so one
# interrupt brings both: the handler reads until LSR says empty, not just
# one byte. That is why a driver loops there.
#
# The bytes come from the "# Input:" line above: rvemu --input "hi" types
# them, and so does the debugger when it opens this lesson. They arrive
# in the UART when the kernel starts listening (the sb to IER below; see
# the uart docs), so both are waiting from then on. The kernel echoes each one to THR, so the
# Console tab shows "hi".
#
# Registers: s1 bytes received, s2 the scause the kernel saw, s3 what
# claim returned, s4 interrupts taken, s5 where the next byte goes; s6 the
# PLIC's threshold[1] (claim[1] is 4 above it), s7 the UART. The handler
# uses t0 and t1.
#
# Watch the Devices tab's PLIC section: after the sb to IER, source 10 is
# "line high, pending" and claim[1] says "a claim returns 10 (uart): SEIP
# = 1", but nothing happens until sie and sstatus allow it. At the claim
# it turns "in service", and after the complete it is gone. The CSRs tab
# shows mip.SEIP following the PLIC.

    .section .text
    .globl _start
_start:                         # machine mode (the firmware)
    la    t0, machine_trap
    csrw  mtvec, t0
    li    t0, 0x200             # bit 9: supervisor external interrupts
    csrw  mideleg, t0           # go to the kernel
    li    t0, 0x1800
    csrc  mstatus, t0           # MPP = 00
    li    t0, 0x800
    csrs  mstatus, t0           # MPP = 01: mret goes to supervisor mode
    la    t0, kernel_main
    csrw  mepc, t0
    mret

kernel_main:                    # supervisor mode: the kernel
    la    t0, kernel_trap
    csrw  stvec, t0

    # The PLIC, as xv6 sets it up (4-byte registers).
    li    s0, 0x0c000000
    li    t0, 1
    sw    t0, 40(s0)            # priority[10] = 1: the UART may interrupt
    li    t1, 0x0c002080        # enable[1]: what context 1 (supervisor) wants
    li    t0, 0x400             # bit 10: the UART
    sw    t0, 0(t1)
    li    s6, 0x0c201000        # threshold[1]
    sw    zero, 0(s6)           # 0: any priority above it interrupts

    # The UART: interrupt when a byte arrives. "hi" is already waiting,
    # so its line goes high now, and the PLIC sets SEIP, but the hart
    # doesn't take it yet: sie and sstatus say no.
    li    s7, 0x10000000
    li    t0, 1
    sb    t0, 1(s7)             # IER = 1
    la    s5, received

    li    t0, 0x200
    csrs  sie, t0               # SEIE: the kernel takes external interrupts
    csrsi sstatus, 2            # SIE: interrupts on in supervisor mode; the
                                # trap comes before the next instruction
wait:                           # the kernel has nothing else to do
    li    t1, 2
    blt   s1, t1, wait          # until two bytes have come in
    ecall                       # Ecall_From_S_Mode: up to the firmware to finish

    .balign 4                   # stvec's low 2 bits are its mode
kernel_trap:                    # supervisor mode; the trap turned SIE off
    csrr  s2, scause            # 0x8000000000000009: supervisor external
    addi  s4, s4, 1             # interrupts taken
    lw    s3, 4(s6)             # claim: which source? 10, now in service
    li    t1, 10
    bne   s3, t1, kernel_done
read_more:                      # uartintr: everything that is waiting
    lbu   t0, 5(s7)             # LSR
    andi  t0, t0, 1             # DR: a byte waiting?
    beqz  t0, kernel_done
    lbu   t0, 0(s7)             # RBR: take it
    sb    t0, 0(s5)             # keep it
    addi  s5, s5, 1
    addi  s1, s1, 1
    sb    t0, 0(s7)             # echo it to THR: the console shows it
    j     read_more
kernel_done:
    sw    s3, 4(s6)             # complete: source 10 may interrupt again
    sret                        # back to wait, SIE on again

    .balign 4                   # mtvec's low 2 bits are its mode
machine_trap:                   # machine mode: check what happened
    addi  t0, s1, -2
    seqz  t0, t0                # 1: two bytes received
    la    t1, received
    lhu   t1, 0(t1)
    li    t2, 0x6968            # 'h' (0x68) then 'i' (0x69), little-endian
    sub   t1, t1, t2
    seqz  t1, t1                # 1: they were "hi"
    add   t0, t0, t1
    li    t2, 1
    slli  t2, t2, 63
    addi  t2, t2, 9             # bit 63 (an interrupt) + 9 (supervisor external)
    sub   t1, s2, t2
    seqz  t1, t1                # 1: the kernel saw a supervisor external interrupt
    add   t0, t0, t1
    addi  t1, s3, -10
    seqz  t1, t1                # 1: claim said source 10, the UART
    add   t0, t0, t1
    addi  t1, s4, -1
    seqz  t1, t1                # 1: one interrupt brought both bytes
    add   a0, t0, t1            # a0 = 5
    csrw  mtvec, zero           # no handler, so ebreak stops the machine
    ebreak

    .section .data
received:
    .space 8
