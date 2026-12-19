# T5b (1): a user program under the page table. The kernel's pages (its
# code and its stack, each a megapage mapped to itself) have no U; the
# user program's two pages have U: its code at virtual 0x00400000 (the
# physical page 0x80001000, below) and its data at 0x00401000. The kernel
# irets into user mode at 0x00400000; the user program uses its own data,
# then makes a system call: the trap runs the kernel's handler, in kernel
# pages again, which doubles a0 and irets back. The user's ebreak ends it.
# expect: s2=00001234
# expect: s3=0040001c
# expect: s4=0000002a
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
        csrw  sscratch, t0      # the kernel stack a trap from user mode uses
        li    t0, 0x80080100    # paging on: the top table at 0x80100000
        csrw  satp, t0
        sfence.vma

        # Into user mode: a frame "pc = 0x00400000, sp = the top of the
        # user's data page, user mode (SPP 0)", then iret.
        addi  sp, sp, -144
        li    t0, 0x00400000
        sw    t0, 0(sp)
        li    t1, 0x00402000
        sw    t1, 8(sp)
        li    t1, 0x20
        sw    t1, 128(sp)       # status: SPIE, SPP 0
        sret                    # iret: user mode, at virtual 0x00400000

handler:                        # kernel mode, kernel pages; sp = the frame
        csrr  t0, scause
        li    t1, 8
        bne   t0, t1, other
        lw    t0, 0(sp)
        addi  t0, t0, 4
        sw    t0, 0(sp)         # back after the ecall
        lw    t1, 40(sp)
        add   t1, t1, t1
        sw    t1, 40(sp)        # the result: a0 doubled
        sret                    # iret: back to the user's pages
other:                          # the user's ebreak (scause 3): stop here
        csrw  stvec, zero
        ebreak

        .org  0x1000            # the user program: physical 0x80001000
user:                           # it runs at virtual 0x00400000
        li    t0, 0x1234
        sw    t0, -4(sp)        # its stack, in its own data page (U, R W)
        lw    s2, -4(sp)
        li    a0, 21
        ecall                   # a system call: the kernel doubles a0
        mv    s4, a0            # 42
        auipc s3, 0             # where it runs: 0x0040001c, a user address
        ebreak

        .section .tables, "aw"
root:                           # the top-level table, at 0x80100000
        .org  root + 0x001*4    # entry 1: 0x00400000.. (the user's addresses)
        .word (0x80101000 >> 2) | V         # points to the second-level table
        .org  root + 0x200*4    # entry 0x200: the kernel's code, to itself (no U)
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 0x207*4    # entry 0x207: the kernel's stack, to itself (no U)
        .word (0x81c00000 >> 2) | V|R|W
        .org  root + 4096
level0:                         # the user's pages, at 0x80101000
        .word (0x80001000 >> 2) | V|R|X|U   # 0x00400000: its code
        .word (0x80102000 >> 2) | V|R|W|U   # 0x00401000: its data
        .org  level0 + 4096
