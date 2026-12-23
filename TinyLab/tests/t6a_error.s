# T6a (4): commands the disk can't do. Block 9 of a 4-block disk, then a
# buffer that doesn't fit in RAM (it would run past its end): each
# finishes with DONE and ERROR (6), and copies nothing. A new command
# starts with ERROR off.
# args: --disk build/tests/disk.img
# expect: s2=00000006
# expect: s3=11111111
# expect: s4=00000006
# expect: s5=00000002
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
        sw    t0, 0(s1)
        sw    s1, ADDR(s0)
        li    t0, 9
        sw    t0, BLOCK(s0)     # past the end: blocks 0..3
        li    t0, 1
        sw    t0, COMMAND(s0)
        call  wait_done
        lw    s2, STATUS(s0)    # 6: DONE, ERROR
        lw    s3, 0(s1)         # 11111111: nothing read
        sw    zero, ACK(s0)
        li    t0, 1
        sw    t0, BLOCK(s0)     # a real block now,
        li    t0, 0x81fffc01
        sw    t0, ADDR(s0)      # but 1024 bytes from here run past RAM's end
        li    t0, 1
        sw    t0, COMMAND(s0)
        call  wait_done
        lw    s4, STATUS(s0)    # 6 again
        sw    zero, ACK(s0)
        sw    s1, ADDR(s0)      # a good buffer: this one works
        li    t0, 1
        sw    t0, COMMAND(s0)
        call  wait_done
        lw    s5, STATUS(s0)    # 2: DONE, ERROR off
        ebreak

wait_done:
        lw    t0, STATUS(s0)
        andi  t0, t0, 2
        beqz  t0, wait_done
        ret
