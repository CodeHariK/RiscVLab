# T5c (2): the CPU sets D. A store through 0x40000000 sets A and D in
# its entry: the page was written, so a kernel would have to save it
# before reusing the memory. The trace shows each store's virtual and
# physical address.
# args: --trace
# expect: s2=200408c7
# expect: [40000000 -> 80102000]=00001234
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
        li    t0, 0x80080100
        csrw  satp, t0
        sfence.vma
        li    t0, 0x40000000
        li    t1, 0x1234
        sw    t1, 0(t0)         # a store: A and D
        li    t2, 0x80101000
        lw    s2, 0(t2)         # the entry: 20040807 | A | D = 200408c7
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x100*4
        .word (0x80101000 >> 2) | V
        .org  root + 0x200*4
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
level0:
        .word (0x80102000 >> 2) | V|R|W     # 0x40000000 -> 0x80102000
        .org  level0 + 4096
