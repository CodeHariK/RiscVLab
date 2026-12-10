# T4b: wfi with no interrupt enabled could never end: the machine stops.
# (In user mode wfi is illegal.)
# expect: stopped: wfi with nothing left that could wake it at pc=80000000

        .text
        .globl _start
_start:
        wfi                     # sie is 0: nothing could wake it
