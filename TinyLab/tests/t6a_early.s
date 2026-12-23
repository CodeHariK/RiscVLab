# T6a (2): why a driver must wait. The buffer holds 0x11111111; right
# after COMMAND the disk is BUSY and the buffer still holds the old
# bytes. Only once DONE is set is the block there.
# args: --disk build/tests/disk.img
# expect: s2=00000001
# expect: s3=11111111
# expect: s4=636f6c62
# expect: stopped: breakpoint

        .equ  DISK, 0xF0003000  # the disk registers
        .equ  BLOCK, 0x00       # the block number
        .equ  ADDR, 0x04        # the buffer in RAM (a physical address)
        .equ  COMMAND, 0x08     # 1: read the block, 2: write it
        .equ  STATUS, 0x0C      # bit 0 BUSY, bit 1 DONE, bit 2 ERROR
        .equ  ACK, 0x10         # any value: DONE off
        .equ  SIZE, 0x14        # the size in blocks

        .text
        .globl _start
_start:
        li    s0, DISK
        li    s1, 0x80010000
        li    t0, 0x11111111
        sw    t0, 0(s1)         # the buffer's old contents
        li    t0, 1
        sw    t0, BLOCK(s0)
        sw    s1, ADDR(s0)
        sw    t0, COMMAND(s0)   # read block 1
        lw    s2, STATUS(s0)    # 1: BUSY
        lw    s3, 0(s1)         # too early: still 11111111
wait:
        lw    t0, STATUS(s0)
        andi  t0, t0, 2
        beqz  t0, wait
        lw    s4, 0(s1)         # now the block: "bloc"
        ebreak
