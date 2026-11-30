# rvc_check.s: self-checking test of compressed (C extension) instructions.
# Assembled with C (tests/programs/Makefile), so the assembler also
# compresses ordinary instructions where it can (li a0, 1 becomes
# c.li a0,1); each check names the c. forms it tests. After the final
# ebreak comes every RV64C form once, never run, so make test's
# disassembly check (the emulator's listing against objdump's) sees them
# all.
#
# Registers: a0 holds the check's number. The compressed forms with 3-bit
# registers only reach x8..x15 (s0, s1, a0..a5), so the checks use s0, s1
# and a1..a5 for those.
#
# Exit code: 0 = all passed, otherwise the number of the first failing check.

    .section .text
    .globl _start
_start:
    # 1: immediates: c.li, c.addi, c.addiw, c.lui
    li     a0, 1
    c.li   s0, -5
    c.addi s0, 7                # -5 + 7 = 2
    c.li   s1, -1
    c.addiw s1, 0               # sign-extend the low 32 bits: still -1
    c.lui  t0, 0xfffff          # 0xfffff << 12, sign-extended: -4096
    li     t1, 2
    bne    s0, t1, fail
    li     t1, -1
    bne    s1, t1, fail
    li     t1, -4096
    bne    t0, t1, fail

    # 2: register to register: c.mv, c.add, c.sub, c.xor, c.or, c.and,
    #    c.addw (wraps at 32 bits, then sign-extends)
    li     a0, 2
    c.li   s0, 12
    c.li   s1, 10
    c.mv   a1, s0
    c.add  a1, s1               # 22
    c.mv   a2, s0
    c.sub  a2, s1               # 2
    c.mv   a3, s0
    c.xor  a3, s1               # 12 ^ 10 = 6
    c.mv   a4, s0
    c.or   a4, s1               # 14
    c.mv   a5, s0
    c.and  a5, s1               # 8
    li     t1, 22
    bne    a1, t1, fail
    li     t1, 2
    bne    a2, t1, fail
    li     t1, 6
    bne    a3, t1, fail
    li     t1, 14
    bne    a4, t1, fail
    li     t1, 8
    bne    a5, t1, fail
    li     s0, 0x7fffffff
    c.li   s1, 1
    c.addw s0, s1               # 0x80000000 as a 32-bit sum: -2147483648
    li     t1, -2147483648
    bne    s0, t1, fail

    # 3: shifts and c.andi
    li     a0, 3
    c.li   a1, -16
    c.srai a1, 2                # -4: the sign comes in from the left
    c.li   a2, -16
    c.srli a2, 60               # 0xf: zeros come in
    c.li   a3, 3
    c.slli a3, 4                # 48
    c.li   a4, 31
    c.andi a4, 12               # 12
    li     t1, -4
    bne    a1, t1, fail
    li     t1, 15
    bne    a2, t1, fail
    li     t1, 48
    bne    a3, t1, fail
    li     t1, 12
    bne    a4, t1, fail

    # 4: memory: c.addi16sp, c.addi4spn, the sp forms (c.sdsp c.ldsp
    #    c.swsp c.lwsp) and the rs1' forms (c.sd c.ld c.sw c.lw)
    li     a0, 4
    la     sp, stack_top
    c.addi16sp sp, -64          # a stack frame
    c.li   a1, 21
    c.sdsp a1, 8(sp)
    c.ldsp a2, 8(sp)
    c.swsp a1, 16(sp)
    c.lwsp a3, 16(sp)
    c.addi4spn s0, sp, 32       # s0 = sp + 32: an address in the frame
    c.sd   a1, 8(s0)
    c.ld   a4, 8(s0)
    c.sw   a1, 4(s0)
    c.lw   a5, 4(s0)
    li     t1, 21
    bne    a2, t1, fail
    bne    a3, t1, fail
    bne    a4, t1, fail
    bne    a5, t1, fail
    sub    t1, s0, sp
    li     t2, 32
    bne    t1, t2, fail
    c.addi16sp sp, 64           # the frame is gone

    # 5: c.beqz, c.bnez, c.j: each skips the jump to fail
    li     a0, 5
    c.li   a1, 0
    c.beqz a1, 1f
    j      fail
1:  c.li   a1, 1
    c.bnez a1, 2f
    j      fail
2:  c.j    3f
    j      fail
3:

    # 6: c.jalr links the next instruction, pc + 2; c.jr returns
    li     a0, 6
    li     s1, 0
    la     a1, subroutine
    c.jalr a1
after_call:
    li     t1, 1
    bne    s1, t1, fail         # the subroutine ran
    la     t1, after_call
    bne    ra, t1, fail         # ra = c.jalr's address + 2

pass:
    li     a0, 0
fail:
    ebreak

subroutine:
    c.li   s1, 1
    c.jr   ra

    # Never run: every RV64C form once, for the disassembly check (the
    # same list as emulator/unit_tests/compressed_vectors.py).
all_forms:
    c.addi4spn s0, sp, 16
    c.addi4spn a5, sp, 1020
    c.lw a0, 4(s1)
    c.lw a5, 124(a4)
    c.ld a0, 8(s1)
    c.ld a5, 248(a4)
    c.sw a0, 4(s1)
    c.sw a5, 124(a4)
    c.sd a0, 8(s1)
    c.sd a5, 248(a4)
    c.nop
    c.addi a0, 1
    c.addi t0, -32
    c.addi t0, 31
    c.addiw a0, 1
    c.addiw a1, -1
    c.li a0, 0
    c.li t1, -32
    c.li t1, 31
    c.addi16sp sp, -64
    c.addi16sp sp, 496
    c.addi16sp sp, -512
    c.lui a0, 1
    c.lui s1, 0xfffff
    c.lui t2, 31
    c.lui t2, 0xfffe0
    c.srli a0, 1
    c.srli s1, 63
    c.srai a0, 3
    c.srai a5, 32
    c.andi a0, -1
    c.andi s0, 15
    c.sub a0, a1
    c.xor s0, a5
    c.or a2, a3
    c.and a4, s1
    c.subw a0, a1
    c.addw a5, a4
    c.j .+64
    c.j .-2048
    c.j .+2046
    c.beqz a0, .+16
    c.beqz s1, .-256
    c.bnez a5, .+254
    c.slli a0, 1
    c.slli t6, 63
    c.lwsp a0, 0(sp)
    c.lwsp ra, 252(sp)
    c.ldsp a0, 0(sp)
    c.ldsp ra, 504(sp)
    c.jr a0
    c.jr ra
    c.mv a0, a1
    c.ebreak
    c.jalr a5
    c.add a0, a1
    c.add t0, t6
    c.swsp a0, 0(sp)
    c.swsp ra, 252(sp)
    c.sdsp a0, 0(sp)
    c.sdsp ra, 504(sp)

    # The stack in .bss: zeros, not stored in the file, so the raw binary
    # (rvc_check.bin) is just the code.
    .section .bss
    .balign 16
stack:
    .space 256
stack_top:
