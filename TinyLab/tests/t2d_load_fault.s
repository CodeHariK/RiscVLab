# T2d: a load from an address with nothing there stops the machine (once
# traps exist: a load fault, cause 5).
# expect: stopped: load fault at pc=80000000 after 1 steps (address 00000000)

        .text
        .globl _start
_start:
        lw    a0, 0(zero)       # address 0: no RAM, no device
        ebreak
