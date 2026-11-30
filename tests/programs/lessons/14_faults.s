# Lesson 14: Faults
# Mistakes become traps too: an illegal instruction, a load from nowhere and a store to nowhere. The handler counts them.
# Expect: exit 62
# Docs: why-traps, Illegal_Instruction, Load_Access_Fault, Store_Access_Fault, Instruction_Address_Misaligned, mtval
#
# Three deliberate mistakes, each a different trap cause:
#    2  Illegal_Instruction             (mtval = the instruction's bits)
#    5  Load_Access_Fault               (mtval = the address)
#    7  Store_Access_Fault              (mtval = the address)
# The faulting instruction changes nothing else. One handler takes all
# three: it counts them in s0, adds the causes in s1 and skips each one
# (4 bytes: the lessons are assembled without compressed instructions).
# a0 = 3 traps * 16 + (2 + 5 + 7) = 62.
#
# A mistake that isn't here: a jump to a misaligned address
# (Instruction_Address_Misaligned, cause 0). This hart has the C
# extension, so instructions only need to be 2-byte aligned, and no
# jump can miss that: jalr clears bit 0, and jal and branch offsets are
# even. A jump to target + 2 just runs whatever is there.

    .section .text
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    li   s0, 0              # number of traps
    li   s1, 0              # sum of their mcause values
    .word 0xffffffff        # not a valid instruction: trap, mcause 2
    li   t1, 0x1000
    ld   t2, 0(t1)          # nothing in memory at 0x1000: trap, mcause 5
    sd   t2, 0(t1)          # nor to store to: trap, mcause 7
    slli a0, s0, 4          # a0 = traps * 16 + sum of causes
    add  a0, a0, s1         #    = 3 * 16 + (2 + 5 + 7) = 62
    csrw mtvec, zero
    ebreak

    .balign 4
handler:
    addi s0, s0, 1          # count it
    csrr t5, mcause
    add  s1, s1, t5         # add up the causes
    csrr t6, mepc
    addi t6, t6, 4          # skip the faulting instruction
    csrw mepc, t6
    mret
