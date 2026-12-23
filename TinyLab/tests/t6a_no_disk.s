# T6a (6): no disk (tinyemu without --disk): SIZE is 0 and every command
# finishes with ERROR.
# expect: s2=00000000
# expect: s3=00000006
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
        lw    s2, SIZE(s0)      # 0 blocks
        li    t0, 0x80010000
        sw    t0, ADDR(s0)
        li    t0, 1
        sw    t0, COMMAND(s0)   # read block 0: there is none
wait:
        lw    t0, STATUS(s0)
        andi  t0, t0, 2
        beqz  t0, wait
        lw    s3, STATUS(s0)    # 6: DONE, ERROR
        ebreak
