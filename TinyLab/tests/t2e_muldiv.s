# T2e: multiply and divide, with the spec's results for dividing by zero
# and for the one signed overflow.
# expect: stopped: breakpoint
# expect: a0=ffffffcf
# expect: a1=00000000
# expect: a2=00000001
# expect: a3=00000000
# expect: a4=00000000
# expect: a5=fffffffe
# expect: a6=ffffffff
# expect: s4=ffffffff
# expect: s5=fffffffd
# expect: s6=ffffffff
# expect: s7=fffffffd
# expect: s8=00000001
# expect: s9=7ffffffc
# expect: s10=00000001
# expect: s11=ffffffff
# expect: t4=ffffffff
# expect: t5=fffffff9
# expect: t6=00000007
# expect: s1=80000000
# expect: gp=00000000

        .text
        .globl _start
_start:
        li    t0, 7
        li    t1, -7
        li    t2, 2
        li    t3, -2
        li    s2, 0x10000       # 2^16
        li    s3, -1            # 0xffffffff

        # mul: the low 32 bits of the product.
        mul   a0, t0, t1        # 7 * -7 = -49: 0xffffffcf
        mul   a1, s2, s2        # 2^32: its low 32 bits are 0
        # The high 32 bits: mulh (signed x signed), mulhsu (signed x
        # unsigned), mulhu (unsigned x unsigned).
        mulhu a2, s2, s2        # 2^32: the high half is 1
        mulh  a3, t1, t3        # -7 * -2 = 14: high half 0
        mulh  a4, s3, s3        # -1 * -1 = 1: high half 0
        mulhu a5, s3, s3        # 0xffffffff^2 = 0xfffffffe_00000001: 0xfffffffe
        mulhsu a6, s3, s3       # -1 * 0xffffffff = 0xffffffff_00000001: 0xffffffff
        mulh  s4, t1, s2        # -7 * 2^16, negative: the high half is all ones

        # div / rem round toward zero; the remainder takes the dividend's sign.
        div   s5, t1, t2        # -7 / 2 = -3
        rem   s6, t1, t2        # -7 % 2 = -1
        div   s7, t0, t3        # 7 / -2 = -3
        rem   s8, t0, t3        # 7 % -2 = 1
        divu  s9, t1, t2        # 0xfffffff9 / 2 = 0x7ffffffc (unsigned)
        remu  s10, t1, t2       # 0xfffffff9 % 2 = 1

        # Dividing by zero doesn't trap: quotient all ones, remainder the dividend.
        div   s11, t0, zero     # -1
        divu  t4, t0, zero      # 0xffffffff
        rem   t5, t1, zero      # -7
        remu  t6, t0, zero      # 7

        # The signed overflow: -2147483648 / -1 doesn't fit; it gives itself, remainder 0.
        li    s0, 0x80000000
        div   s1, s0, s3        # 0x80000000
        rem   gp, s0, s3        # 0
        ebreak
