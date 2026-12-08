# T2b: a bit pattern that is no instruction is an illegal instruction
# trap (scause 2, stval its bits; with no handler it stops the machine):
# an R-type sll with funct7 0100000, which only sub and sra may have.
# expect: stopped: illegal instruction at pc=80000004 after 2 steps
# expect: scause=00000002 stval=40001033
# expect: a0=00000001

        .text
        .globl _start
_start:
        li    a0, 1
        .word 0x40001033        # funct7 0100000, funct3 001 (sll), opcode OP
        li    a0, 2             # not reached
        ebreak
