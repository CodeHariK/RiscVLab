# T5c (3): a store across two pages sets D in both entries. A store
# that faults on its second page sets nothing in the first: the CPU
# checks every byte before it writes, or marks, anything. (The handler
# keeps what it saw and stops; the kernel stack is mapped to itself.)
# expect: s2=200408c7
# expect: s3=20040cc7
# expect: s4=20041007
# expect: s5=0000000f
# expect: s6=40004000
# expect: stopped: breakpoint

        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run as code
        .equ  U, 0x10           # a user page
        .equ  A, 0x40           # accessed (the CPU sets it)
        .equ  D, 0x80           # dirty (the CPU sets it)

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        li    t0, 0x80080100
        csrw  satp, t0
        sfence.vma
        li    t0, 0x40000ffe
        li    t1, 0x11223344
        sw    t1, 0(t0)         # 2 bytes in page 0, 2 in page 1: D in both
        li    t2, 0x80101000
        lw    s2, 0(t2)         # entry 0: 200408c7
        lw    s3, 4(t2)         # entry 1: 20040cc7
        li    t0, 0x40003ffe
        sw    t1, 0(t0)         # page 3, then page 4: not mapped. Store page fault
        ebreak

handler:
        csrr  s5, scause        # 15: store page fault
        csrr  s6, stval         # the first byte that failed: 0x40004000
        li    t2, 0x8010100c
        lw    s4, 0(t2)         # entry 3: 20041007, no A, no D
        csrw  stvec, zero
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x100*4
        .word (0x80101000 >> 2) | V
        .org  root + 0x200*4    # the code and the tables
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 0x207*4    # the kernel stack, for the trap's frame
        .word (0x81c00000 >> 2) | V|R|W
        .org  root + 4096
level0:
        .word (0x80102000 >> 2) | V|R|W     # 0x40000000
        .word (0x80103000 >> 2) | V|R|W     # 0x40001000
        .word 0                             # 0x40002000: nothing
        .word (0x80104000 >> 2) | V|R|W     # 0x40003000
        .word 0                             # 0x40004000: nothing
        .org  level0 + 4096
