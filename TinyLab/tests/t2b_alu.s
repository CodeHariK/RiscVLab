# T2b: the rest of the arithmetic, lui and auipc.
# expect: stopped: breakpoint at pc=8000006c after 28 steps
# expect: a0=00000001
# expect: a1=00000000
# expect: a2=00000001
# expect: a3=00000001
# expect: a4=ffffffff
# expect: a5=0fffffff
# expect: a6=80000000
# expect: a7=ffffffff
# expect: s2=00000000
# expect: s3=00000002
# expect: s4=12345678
# expect: s5=deadbeef
# expect: s6=cc99e897
# expect: s7=12241668
# expect: s8=debdfeff
# expect: s9=edcba987
# expect: s10=000000ef
# expect: s11=000007ff
# expect: t2=80000000
# expect: t3=ef56df77
# expect: t4=6f56df77
# expect: t5=80000064
# expect: t6=80001068

        .text
        .globl _start
_start:
        li    t0, -1            # 0xffffffff: -1 signed, the largest number unsigned
        li    t1, 1

        # Compares: the same bits, signed or unsigned.
        slt   a0, t0, t1        # -1 < 1 signed: 1
        sltu  a1, t0, t1        # 0xffffffff < 1 unsigned: 0
        slti  a2, t0, 0         # -1 < 0: 1
        sltiu a3, t1, -1        # the immediate -1 becomes 0xffffffff, then unsigned: 1 < it: 1

        # Shifts: arithmetic (sra) copies the sign bit, logical (srl) fills with 0.
        srai  a4, t0, 4         # 0xffffffff >> 4, sign kept: 0xffffffff
        srli  a5, t0, 4         # zeros in: 0x0fffffff
        slli  a6, t1, 31        # 1 << 31: 0x80000000
        srai  a7, a6, 31        # the sign bit copied into every bit: 0xffffffff

        # add wraps around; sub.
        add   s2, t0, t1        # 0xffffffff + 1 = 0 (the carry is lost)
        sub   s3, t1, t0        # 1 - (-1) = 2

        # li of a full 32-bit number: lui (top 20 bits) + addi (low 12).
        li    s4, 0x12345678    # lui 0x12345, addi 0x678
        li    s5, 0xdeadbeef    # low part 0xeef is negative as 12 bits: lui 0xdeadc, addi -0x111

        # Logic.
        xor   s6, s4, s5        # 0xcc99e897
        and   s7, s4, s5        # 0x12241668
        or    s8, s4, s5        # 0xdebdfeff
        xori  s9, s4, -1        # xor with all ones = not: 0xedcba987
        andi  s10, s5, 0xff     # the low byte: 0xef
        ori   s11, zero, 0x7ff  # the largest positive 12-bit immediate

        # Register shifts use rs2's low 5 bits only.
        sll   t2, t1, t0        # t0's low 5 bits are 31: 1 << 31 = 0x80000000
        sra   t3, s5, t1        # 0xdeadbeef >> 1, sign kept: 0xef56df77
        srl   t4, s5, t1        # zero in: 0x6f56df77

        # auipc: pc-relative addresses. This is instruction 25: pc 0x80000064.
        auipc t5, 0             # t5 = its own pc: 0x80000064
        auipc t6, 1             # pc 0x80000068 + 0x1000: 0x80001068
        ebreak
