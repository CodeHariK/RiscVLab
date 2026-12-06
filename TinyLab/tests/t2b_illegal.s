# T2b: a bit pattern that is no instruction stops the machine (until
# traps, T3): an R-type sll with funct7 0100000, which only sub and sra
# may have.
# expect: stopped: illegal instruction at pc=80000004 after 2 steps
# expect: a0=00000001

        .text
        .globl _start
_start:
        li    a0, 1
        .word 0x40001033        # funct7 0100000, funct3 001 (sll), opcode OP
        li    a0, 2             # not reached
        ebreak
