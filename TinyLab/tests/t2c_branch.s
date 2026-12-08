# T2c: jumps and branches. Every branch kind, taken and not taken: a wrong
# outcome jumps to `fail`, which sets s3 to 0xbad. Then a loop, a call
# and a jalr.
# expect: stopped: breakpoint at pc=
# expect: s3=00000001
# expect: a0=00000037
# expect: a1=0000002a
# expect: a2=00000007

        .text
        .globl _start
_start:
        li    t2, -1            # 0xffffffff
        li    t3, 1

        # Taken: bxx goes to the next label, skipping `j fail`.
        # Not taken: bxx to fail must fall through.
        beq   t3, t3, 1f        # 1 == 1
        j     fail
1:      beq   t3, t2, fail      # 1 != -1: not taken
        bne   t3, t2, 2f
        j     fail
2:      bne   t3, t3, fail
        blt   t2, t3, 3f        # -1 < 1 signed
        j     fail
3:      blt   t3, t2, fail      # 1 < -1: no
        bge   t3, t2, 4f        # 1 >= -1
        j     fail
4:      bge   t2, t3, fail      # -1 >= 1: no
        bge   t3, t3, 5f        # equal counts as >=
        j     fail
5:      bltu  t3, t2, 6f        # 1 < 0xffffffff unsigned
        j     fail
6:      bltu  t2, t3, fail      # 0xffffffff < 1: no
        bgeu  t2, t3, 7f        # 0xffffffff >= 1
        j     fail
7:      bgeu  t3, t2, fail

        # A loop: a0 = 1 + 2 + ... + 10 = 55, with a backward branch.
        li    a0, 0
        li    t0, 1
        li    t1, 11
loop:   add   a0, a0, t0
        addi  t0, t0, 1
        bne   t0, t1, loop

        # A call: jal puts the return address in ra; ret comes back to it.
        li    a1, 21
        call  double            # jal ra, double: a1 = 42
        # jalr clears the target's bit 0: 1 + the address of `seven` lands on it.
        la    t4, seven
        jalr  ra, 1(t4)         # a2 = 7

        li    s3, 1             # every check passed
        ebreak

double: add   a1, a1, a1
        ret                     # jalr zero, 0(ra)

seven:  li    a2, 7
        ret

fail:   li    s3, 0xbad
        ebreak
