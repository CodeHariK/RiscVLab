# T6a (3): write a block, then read it back. Two words are put in a
# buffer (the rest of it is 0) and written to block 2 (COMMAND 2); then
# block 2 is read into another buffer. Same words, and 0 where the
# image's text was: the whole block was written.
# args: --disk build/tests/disk.img
# expect: s2=64636261
# expect: s3=12345678
# expect: s4=00000000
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
        li    s1, 0x80010000    # buffer A: to write
        li    t0, 0x64636261    # "abcd"
        sw    t0, 0(s1)
        li    t0, 0x12345678
        sw    t0, 1020(s1)      # its last word
        li    t0, 2
        sw    t0, BLOCK(s0)
        sw    s1, ADDR(s0)
        sw    t0, COMMAND(s0)   # 2: write buffer A to block 2
        call  wait_done
        li    s1, 0x80011000    # buffer B: to read into
        sw    s1, ADDR(s0)
        li    t0, 1
        sw    t0, COMMAND(s0)   # 1: read block 2 (BLOCK is still 2)
        call  wait_done
        lw    s2, 0(s1)         # 64636261
        lw    s3, 1020(s1)      # 12345678
        lw    s4, 4(s1)         # 0: the text that was there is gone
        ebreak

wait_done:                      # until DONE, then ACK
        lw    t0, STATUS(s0)
        andi  t0, t0, 2
        beqz  t0, wait_done
        sw    zero, ACK(s0)
        ret
