# T5b (2): a user program that reaches for the kernel. Same pages as
# t5b_user; this time the user program loads from 0x80000000, the
# kernel's code: mapped, but without U, so from user mode it is a load
# page fault (scause 13, stval the address). The handler keeps what the
# trap said and stops.
# expect: s3=0000000d
# expect: s4=80000000
# expect: s5=00000020
# expect: stopped: breakpoint
# expect: mode=kernel

        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run as code
        .equ  U, 0x10           # a user page

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        li    t0, 0x82000000
        csrw  sscratch, t0
        li    t0, 0x80080100
        csrw  satp, t0
        sfence.vma
        addi  sp, sp, -144      # into user mode at 0x00400000, as t5b_user
        li    t0, 0x00400000
        sw    t0, 0(sp)
        li    t1, 0x00402000
        sw    t1, 8(sp)
        li    t1, 0x20
        sw    t1, 128(sp)
        sret

handler:
        csrr  s3, scause        # 13: load page fault
        csrr  s4, stval         # the address: 0x80000000
        lw    s5, 128(sp)       # the status saved: SPP 0, it came from user mode
        csrw  stvec, zero
        ebreak

        .org  0x1000            # the user program: physical 0x80001000
user:                           # at virtual 0x00400000
        li    t0, 0x80000000
        lw    t1, 0(t0)         # a kernel page (no U): load page fault
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x001*4
        .word (0x80101000 >> 2) | V
        .org  root + 0x200*4    # the kernel's code (no U)
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 0x207*4    # the kernel's stack (no U)
        .word (0x81c00000 >> 2) | V|R|W
        .org  root + 4096
level0:
        .word (0x80001000 >> 2) | V|R|X|U
        .word (0x80102000 >> 2) | V|R|W|U
        .org  level0 + 4096
