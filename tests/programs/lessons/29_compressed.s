# Lesson 29: Compressed instructions
# The same small function three times: in 4-byte instructions, in compressed 2-byte ones (the C extension), and compressed except where a register is out of reach. They give the same answer; the program measures their sizes.
# Expect: exit 14
# Docs: encodings, addi, lw, jalr, misa
#
# Most instructions a compiler writes are simple: add a small number,
# move a register, load at a small offset, return. The C extension gives
# the common ones a 2-byte form, so code shrinks by about a quarter and
# more of it fits in the cache. RISC-V GCC uses it by default; xv6 is
# full of it.
#
# How the hart tells: the low 2 bits of every 4-byte instruction are 11
# (look at any opcode: 0010011, 0000011, ...). Anything else starts a
# 2-byte one, and those 2 bits are its quadrant (00, 01 or 10). A
# compressed instruction is just a short way to write an ordinary one: the
# hart expands it and runs that.
#
# The squeeze comes from three tricks:
# - one register is both source and destination: c.addi a1, 4 is
#   addi a1, a1, 4 (rd = rs1, so 5 bits instead of 10).
# - many forms reach only x8..x15 (s0, s1, a0..a5), the registers code uses
#   most, in 3 bits: written rd', rs1', rs2'.
# - immediates are small, and offsets are scaled: c.lw's offset is a
#   multiple of 4 from 0 to 124, so its low 2 bits aren't stored.
#
# Reading one: c.li a0, 0 is 0x4501. Its format is CI:
#
#   bits    15..13   12       11..7     6..2       1..0
#           funct3   imm[5]   rd        imm[4:0]   op
#   0x4501  010      0        01010     00000      01
#           c.li              a0 (x10)  0          quadrant 1
#
# It stands for addi a0, zero, 0. The Encoding tab draws these fields for
# every compressed instruction, then the 4-byte one it stands for.
#
# The function, sum: add up a2 words starting at a1, answer in a0.
#
#   sum_full    7 instructions x 4 bytes  = 28 bytes
#   sum_short   7 instructions x 2 bytes  = 14 bytes: every one fits a short form
#   sum_partly  6 x 2 + one 4-byte lw     = 16 bytes: it loads into t0 (x5),
#               which isn't in x8..x15, so c.lw can't name it
#
# The assembler picks: with .option rvc it uses a short form whenever one
# fits, with .option norvc it never does. This file is assembled with C
# (tests/programs/Makefile) but starts with norvc, so only the three
# sum copies below the main program differ.
#
# What changes when instructions can be 2 bytes: pc moves on by 2 after
# one; a jump's return address is pc + 2 after c.jalr; and the next
# instruction can start at any even address (only odd ones would be
# misaligned). jal and the branches are relative, so they don't care.
#
# Registers: a1 the array, a2 the count, a0 the sum; s1 adds up which
# checks passed. sum_partly uses t0 for the word it loads.
#
# Watch the Disassembly tab: in the sum copies the addresses go up by 2,
# the bits are 4 hex digits, and the names start with c.. Step into
# sum_short and look at the Encoding tab and the Steps tab's fetch line:
# "2 bytes, compressed: c.lw a3,0(a1) = lw a3,0(a1)".

    .section .text
    .option norvc               # 4-byte instructions, except where it says rvc
    .globl _start
_start:
    li    s1, 0                 # checks passed

    # The same sum three times: 1 + 2 + 3 + 4 + 5 = 15 each.
    la    a1, numbers
    li    a2, 5
    call  sum_full
    li    t1, 15
    bne   a0, t1, 1f
    addi  s1, s1, 1
1:  la    a1, numbers
    li    a2, 5
    call  sum_short
    li    t1, 15
    bne   a0, t1, 2f
    addi  s1, s1, 1
2:  la    a1, numbers
    li    a2, 5
    call  sum_partly
    li    t1, 15
    bne   a0, t1, 3f
    addi  s1, s1, 1
3:
    # Their sizes, from the labels around them: 28, 14 and 16 bytes.
    la    t1, sum_full
    la    t2, sum_short
    sub   a3, t2, t1            # sum_full's size (sum_short follows it)
    la    t1, sum_partly
    sub   a4, t1, t2            # sum_short's size
    la    t2, sum_end
    sub   a5, t2, t1            # sum_partly's size
    li    t1, 28
    bne   a3, t1, 4f
    addi  s1, s1, 1
4:  li    t1, 14
    bne   a4, t1, 5f
    addi  s1, s1, 1
5:  li    t1, 16
    bne   a5, t1, 6f
    addi  s1, s1, 1
6:
    # All six checks passed: exit with the bytes the short forms saved.
    li    t1, 6
    li    a0, 1                 # 1: something was wrong
    bne   s1, t1, done
    sub   a0, a3, a4            # 28 - 14 = 14 bytes saved
done:
    ebreak

    # --- sum, in 4-byte instructions (.option norvc) ---
sum_full:
    li    a0, 0                 # addi a0, zero, 0
sum_full_loop:
    lw    a3, 0(a1)
    add   a0, a0, a3
    addi  a1, a1, 4
    addi  a2, a2, -1
    bnez  a2, sum_full_loop     # bne a2, zero, ...
    ret                         # jalr zero, 0(ra)

    # --- the same, compressed: each line becomes a 2-byte instruction ---
    .option push
    .option rvc
sum_short:
    li    a0, 0                 # c.li a0, 0 (CI)
sum_short_loop:
    lw    a3, 0(a1)             # c.lw a3, 0(a1) (CL): a3 and a1 are in x8..x15
    add   a0, a0, a3            # c.add a0, a3 (CR): rd is also a source
    addi  a1, a1, 4             # c.addi a1, 4 (CI)
    addi  a2, a2, -1            # c.addi a2, -1
    bnez  a2, sum_short_loop    # c.bnez a2, ... (CB): a2 is in x8..x15
    ret                         # c.jr ra (CR)

    # --- again, but the word goes to t0 (x5): lw stays 4 bytes ---
sum_partly:
    li    a0, 0                 # c.li a0, 0
sum_partly_loop:
    lw    t0, 0(a1)             # lw: c.lw only reaches x8..x15 for rd'
    add   a0, a0, t0            # c.add a0, t0: c.add takes any register
    addi  a1, a1, 4             # c.addi a1, 4
    addi  a2, a2, -1            # c.addi a2, -1
    bnez  a2, sum_partly_loop   # c.bnez a2, ...
    ret                         # c.jr ra
sum_end:
    .option pop

    .section .data
numbers:
    .word 1, 2, 3, 4, 5
