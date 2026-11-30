# Lesson 31: Reading the disk
# The program sets up the virtio disk the way xv6's virtio_disk_init does, asks it for block 1 (sectors 2 and 3) the way virtio_disk_rw does, takes the disk's interrupt through the PLIC, and prints what it read.
# Expect: exit 6
# Expect output: Hello from the disk!
# Disk: disks/31_virtio_disk.img
# Docs: virtio, plic, mmio, mie, fence
#
# The disk image comes from lessons/disks/31_virtio_disk.s (the "# Disk:"
# line above): rvemu --disk attaches it, and so does the debugger when it
# opens this lesson. Block 0 holds one line of text, block 1 the line
# this program prints.
#
# Talking to the disk takes three steps:
#
# 1. Setup, through its registers (0x10001000, 4 bytes each): check who
#    it is, then the status handshake, each step adding a bit:
#      status = 0                reset
#      status = 1                ACKNOWLEDGE: "I see a device"
#      status = 1|2              DRIVER: "I can drive it"
#      features                  read what it offers, write what we use
#      status = 1|2|8            FEATURES_OK, read back: "we agree"
#      queue 0: size 8, the addresses of its three arrays, ready
#      status = 1|2|8|4          DRIVER_OK: running
#
# 2. A request, built in RAM: a chain of three descriptors (header, data,
#    status byte), its first descriptor put on the available ring, and a
#    store to queue notify:
#      desc 0  header {type 0 = read, sector 2}   16 bytes    NEXT
#      desc 1  buffer                            1024 bytes   NEXT WRITE (the disk writes it)
#      desc 2  status byte (0xff until done)        1 byte    WRITE
#
# 3. The answer: the disk copies the sectors into the buffer, puts 0 in
#    the status byte, puts {desc 0, 1025 bytes written} on the used ring
#    and raises its interrupt: PLIC source 1. Here that goes to machine
#    mode (context 0, MEIP); the handler claims it, acknowledges it at the
#    disk, and completes it.
#
# In the emulator the disk takes no time: the interrupt comes right
# after the store to queue notify. A real disk takes a while, which is
# why the program waits in a loop (xv6 puts the process to sleep).
#
# Registers: s0 the disk, s1 the PLIC, s2 the mcause the handler saw, s3
# what claim returned, s4 interrupts taken, s5 the interrupt status the
# handler saw, s6 the UART, s7 the status register's bits so far; t0 to
# t4 scratch.
#
# Watch the Devices tab's virtio section: status builds up bit by bit,
# queue_desc / queue_driver / queue_device get their addresses, and
# after the notify "last done: read sectors 2-3 (1024 bytes) into ..."
# with the descriptor table below it. The Memory tab shows the buffer
# filling, though no instruction of this program stores to it: the disk
# wrote it.

    .section .text
    .globl _start
_start:
    la    t0, trap
    csrw  mtvec, t0
    li    s0, 0x10001000        # the virtio disk

    # 1. Setup. Is it a virtio disk?
    lw    t0, 0x00(s0)          # magic
    li    t1, 0x74726976        # "virt"
    bne   t0, t1, fail
    lw    t0, 0x04(s0)          # version
    li    t1, 2
    bne   t0, t1, fail
    lw    t0, 0x08(s0)          # device ID: 2, a disk (0: nothing attached)
    bne   t0, t1, fail
    lw    t0, 0x0c(s0)          # vendor ID
    li    t1, 0x554d4551        # "QEMU"
    bne   t0, t1, fail

    sw    zero, 0x70(s0)        # status = 0: reset
    li    s7, 1
    sw    s7, 0x70(s0)          # ACKNOWLEDGE
    ori   s7, s7, 2
    sw    s7, 0x70(s0)          # DRIVER
    lw    t0, 0x10(s0)          # device features, word 0: nothing optional
    sw    t0, 0x20(s0)          # driver features: we use all of them (xv6
                                # clears the ones it doesn't want first)
    ori   s7, s7, 8
    sw    s7, 0x70(s0)          # FEATURES_OK
    lw    t0, 0x70(s0)          # read it back: still set?
    andi  t0, t0, 8
    beqz  t0, fail              # no: the device can't do what we asked

    sw    zero, 0x30(s0)        # queue sel = 0
    lw    t0, 0x44(s0)          # queue ready: must still be 0
    bnez  t0, fail
    lw    t0, 0x34(s0)          # queue num max: room for 8?
    li    t1, 8
    bltu  t0, t1, fail
    sw    t1, 0x38(s0)          # queue num = 8
    la    t0, desc              # the three arrays: low half, then high
    sw    t0, 0x80(s0)
    srli  t0, t0, 32
    sw    t0, 0x84(s0)
    la    t0, avail
    sw    t0, 0x90(s0)
    srli  t0, t0, 32
    sw    t0, 0x94(s0)
    la    t0, used
    sw    t0, 0xa0(s0)
    srli  t0, t0, 32
    sw    t0, 0xa4(s0)
    li    t0, 1
    sw    t0, 0x44(s0)          # queue ready = 1
    ori   s7, s7, 4
    sw    s7, 0x70(s0)          # DRIVER_OK: status = 0xf

    # The PLIC: the disk (source 1) interrupts machine mode (context 0).
    li    s1, 0x0c000000
    li    t0, 1
    sw    t0, 4(s1)             # priority[1] = 1
    li    t1, 0x0c002000        # enable[0]
    li    t0, 2                 # bit 1: the disk
    sw    t0, 0(t1)
    li    t1, 0x0c200000        # threshold[0] = 0
    sw    zero, 0(t1)
    li    t0, 0x800
    csrs  mie, t0               # MEIE: machine external interrupts
    csrsi mstatus, 8            # MIE: interrupts on

    # 2. The request: read block 1, sectors 2 and 3, into buffer.
    la    t0, header
    sw    zero, 0(t0)           # type 0: read (VIRTIO_BLK_T_IN)
    li    t1, 2
    sd    t1, 8(t0)             # sector 2
    la    t3, desc
    sd    t0, 0(t3)             # desc 0: the header, 16 bytes,
    li    t1, 16
    sw    t1, 8(t3)
    li    t1, 1                 # NEXT,
    sh    t1, 12(t3)
    sh    t1, 14(t3)            # next = 1
    la    t0, buffer
    sd    t0, 16(t3)            # desc 1: the buffer, 1024 bytes,
    li    t1, 1024
    sw    t1, 24(t3)
    li    t1, 3                 # NEXT and WRITE (the disk writes it),
    sh    t1, 28(t3)
    li    t1, 2
    sh    t1, 30(t3)            # next = 2
    la    t0, status
    li    t1, 0xff
    sb    t1, 0(t0)             # 0xff until the disk says how it went
    sd    t0, 32(t3)            # desc 2: the status byte, 1 byte,
    li    t1, 1
    sw    t1, 40(t3)
    li    t1, 2                 # WRITE, and the end of the chain
    sh    t1, 44(t3)

    la    t0, avail
    sh    zero, 4(t0)           # ring[0] = 0: the chain starts at desc 0
    fence                       # the ring entry before idx (xv6's
                                # __sync_synchronize)
    li    t1, 1
    sh    t1, 2(t0)             # idx = 1: one request added
    fence
    sw    zero, 0x50(s0)        # queue notify: "queue 0 has work". The
                                # interrupt comes before the next instruction
wait:
    beqz  s4, wait              # until the handler has run

    # 3. The answer.
    la    t0, status
    lbu   t0, 0(t0)
    bnez  t0, fail              # 0: done
    li    s6, 0x10000000        # print the block up to its NUL byte
    la    t3, buffer
print:
    lbu   t4, 0(t3)
    beqz  t4, check
    sb    t4, 0(s6)             # THR
    addi  t3, t3, 1
    j     print

check:
    la    t0, used
    lhu   t1, 2(t0)             # used idx: 1 request done
    addi  t1, t1, -1
    seqz  a0, t1                # 1
    lw    t1, 8(t0)             # used ring[0]: 1025 bytes written
    addi  t1, t1, -1025
    seqz  t1, t1                # 1
    add   a0, a0, t1
    li    t2, 1
    slli  t2, t2, 63
    addi  t2, t2, 11            # bit 63 (an interrupt) + 11 (machine external)
    sub   t1, s2, t2
    seqz  t1, t1                # 1: the handler saw a machine external interrupt
    add   a0, a0, t1
    addi  t1, s3, -1
    seqz  t1, t1                # 1: claim said source 1, the disk
    add   a0, a0, t1
    addi  t1, s5, -1
    seqz  t1, t1                # 1: interrupt status bit 0, the used ring
    add   a0, a0, t1
    addi  t1, s4, -1
    seqz  t1, t1                # 1: one interrupt
    add   a0, a0, t1            # a0 = 6
    j     finish
fail:
    li    a0, 0
finish:
    csrw  mtvec, zero           # no handler, so ebreak stops the machine
    ebreak

    .balign 4                   # mtvec's low 2 bits are its mode
trap:                           # the disk's interrupt; the trap turned MIE off
    csrr  s2, mcause            # 0x800000000000000b: machine external
    addi  s4, s4, 1
    li    t1, 0x0c200004        # claim[0]
    lw    s3, 0(t1)             # which source? 1, the disk: now in service
    lw    s5, 0x60(s0)          # interrupt status: bit 0, the used ring has news
    sw    s5, 0x64(s0)          # interrupt ack: the disk's line drops
    sw    s3, 0(t1)             # complete: source 1 may interrupt again
    mret                        # back to wait, MIE on again

    .section .bss
    .balign 16
desc:   .space 16 * 8           # the descriptor table: 8 entries of 16 bytes
avail:  .space 4 + 2 * 8        # flags, idx, ring[8]
    .balign 16
used:   .space 4 + 8 * 8        # flags, idx, ring[8] of {id, length}
    .balign 16
header: .space 16               # type, reserved, sector
status: .space 1
    .balign 16
buffer: .space 1024             # block 1 lands here
