# T2a: addi, and ebreak to stop.
# expect: stopped: breakpoint at pc=8000000c after 4 steps
# expect: a0=0000002a
# expect: a1=fffffffb
# expect: a2=00000025
# expect: zero=00000000

        .text
        .globl _start
_start:
        addi a0, zero, 42       # a0 = 0 + 42
        addi a1, zero, -5       # a1 = -5: the immediate is signed
        addi a2, a0, -5         # a2 = 42 - 5 = 37 (0x25)
        ebreak                  # stop: the registers are printed
