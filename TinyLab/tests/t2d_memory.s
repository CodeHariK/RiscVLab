# T2d: loads and stores of each width, little-endian byte order, sign and
# zero extension, a misaligned load.
# expect: stopped: breakpoint
# expect: a0=12345678
# expect: a1=00000078
# expect: a2=00000012
# expect: a3=00001234
# expect: a4=00123456
# expect: a5=ffffff80
# expect: a6=00000080
# expect: a7=ffff8001
# expect: s2=00008001
# expect: s3=12348078

        .text
        .globl _start
_start:
        addi  sp, sp, -16       # 16 bytes at the top of RAM to play with
        li    t0, 0x12345678
        sw    t0, 0(sp)
        sw    zero, 4(sp)
        lw    a0, 0(sp)         # the word back: 0x12345678
        lbu   a1, 0(sp)         # little-endian: the lowest byte comes first: 0x78
        lbu   a2, 3(sp)         # and the highest last: 0x12
        lhu   a3, 2(sp)         # the upper halfword: 0x1234
        lw    a4, 1(sp)         # misaligned: bytes 1..4 = 56 34 12 00: 0x00123456

        li    t1, 0x80
        sb    t1, 8(sp)
        lb    a5, 8(sp)         # 0x80 as a signed byte is -128: 0xffffff80
        lbu   a6, 8(sp)         # unsigned: 0x00000080
        li    t2, 0x8001
        sh    t2, 12(sp)
        lh    a7, 12(sp)        # signed halfword: 0xffff8001
        lhu   s2, 12(sp)        # unsigned: 0x00008001

        sb    t1, 1(sp)         # one byte of the word changed
        lw    s3, 0(sp)         # 0x12345678 -> 0x12348078
        ebreak
