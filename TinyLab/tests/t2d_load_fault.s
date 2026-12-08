# T2d: a load from an address with nothing there is a load access fault
# (scause 5, stval the address); with no handler it stops the machine.
# expect: stopped: load access fault at pc=80000000 after 1 steps
# expect: scause=00000005 stval=00000000

        .text
        .globl _start
_start:
        lw    a0, 0(zero)       # address 0: no RAM, no device
        ebreak
