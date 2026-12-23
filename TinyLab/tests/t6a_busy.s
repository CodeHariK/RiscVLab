# T6a (5): one command at a time. While block 1 is being read, the
# program changes BLOCK to 2 and asks for a write: the write is ignored
# (the disk is BUSY), and the read goes on with the block it started
# with. Afterwards block 2 is still the image's text: nothing wrote it.
# args: --disk build/tests/disk.img
# expect: s2=636f6c62
# expect: s3=3a31206b
# expect: s4=3a32206b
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
        li    t0, 1
        sw    t0, BLOCK(s0)
        sw    s1, ADDR(s0)
        sw    t0, COMMAND(s0)   # read block 1
        li    t0, 2
        sw    t0, BLOCK(s0)     # the next block, already
        sw    t0, COMMAND(s0)   # write: ignored, the disk is busy
        call  wait_done
        lw    s2, 0(s1)         # "bloc"
        lw    s3, 4(s1)         # "k 1:": block 1, as the read began
        li    s1, 0x80011000
        sw    s1, ADDR(s0)
        li    t0, 1
        sw    t0, COMMAND(s0)   # read block 2 (BLOCK is 2)
        call  wait_done
        lw    s4, 4(s1)         # "k 2:": its text, not written over
        ebreak

wait_done:
        lw    t0, STATUS(s0)
        andi  t0, t0, 2
        beqz  t0, wait_done
        sw    zero, ACK(s0)
        ret
