# T5c (1): the CPU sets A. A load through 0x40000000 (a 4 KB page,
# second-level entry at 0x80101000) sets A in that entry, not D: the
# page was used, not written. The pointer entry above it is left alone.
# Fetching the code sets A in the code's megapage entry too. (The tables
# are in RAM's first 4 MB, mapped to itself, so they can be read back.)
# expect: s2=20040847
# expect: s3=20040401
# expect: s4=2000004f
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
        li    t0, 0x80080100    # paging on: the top table at 0x80100000
        csrw  satp, t0
        sfence.vma
        li    t0, 0x40000000
        lw    t1, 0(t0)         # a load: the page's entry gets A
        li    t2, 0x80101000
        lw    s2, 0(t2)         # its entry: 20040807 | A = 20040847
        li    t2, 0x80100400
        lw    s3, 0(t2)         # the pointer to it: 20040401, unchanged
        li    t2, 0x80100800
        lw    s4, 0(t2)         # the code's megapage: 2000000f | A = 2000004f
        ebreak

        .section .tables, "aw"
root:                           # the top-level table, at 0x80100000
        .org  root + 0x100*4    # 0x40000000..: a second-level table
        .word (0x80101000 >> 2) | V
        .org  root + 0x200*4    # RAM's first 4 MB to itself (code, tables)
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
level0:                         # at 0x80101000
        .word (0x80102000 >> 2) | V|R|W     # 0x40000000 -> 0x80102000
        .org  level0 + 4096
