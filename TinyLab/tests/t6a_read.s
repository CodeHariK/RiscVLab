# T6a (1): read a block. Say which block (BLOCK) and where in RAM to put
# it (ADDR), then COMMAND 1. The disk is busy for a while (100 steps);
# the driver waits until STATUS says DONE, then the block is in RAM.
# disk.img's block 1 starts "block 1: hello from the disk". ACK turns
# DONE off again.
# args: --disk build/tests/disk.img
# expect: s2=00000002
# expect: s3=636f6c62
# expect: s4=3a31206b
# expect: s5=00000000
# expect: s6=00000004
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
        li    t0, 1
        sw    t0, BLOCK(s0)     # block 1
        li    s1, 0x80010000
        sw    s1, ADDR(s0)      # into RAM at 0x80010000
        li    t0, 1
        sw    t0, COMMAND(s0)   # read
wait:
        lw    t0, STATUS(s0)
        andi  t0, t0, 2
        beqz  t0, wait          # until DONE
        lw    s2, STATUS(s0)    # 2: DONE (no longer BUSY)
        lw    s3, 0(s1)         # "bloc": 636f6c62 (little-endian: b is the low byte)
        lw    s4, 4(s1)         # "k 1:": 3a31206b
        sw    zero, ACK(s0)     # seen: DONE off
        lw    s5, STATUS(s0)    # 0
        lw    s6, SIZE(s0)      # 4 blocks: disk.img is 4 KB
        ebreak
