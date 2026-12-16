# T5a, one idea at a time (2): a 4 KB page. Virtual 0x40000000 is mapped
# to physical 0x80102000 through a second-level table: its top-level
# entry has V only, "the next table is at ...". One store through the
# virtual address, read back at the physical one (RAM's first 4 MB still
# maps to itself, as in t5a_megapage).
# expect: s2=00001234
# expect: stopped: breakpoint

        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run as code

        .text
        .globl _start
_start:
        li    t0, 0x80080100    # paging on: the top table at 0x80100000
        csrw  satp, t0
        sfence.vma
        li    t0, 0x40000000
        li    t1, 0x1234
        sw    t1, 0(t0)         # virtual 0x40000000: two levels -> physical 0x80102000
        li    t2, 0x80102000
        lw    s2, 0(t2)         # the same word, by its physical address: 0x1234
        ebreak

        .section .tables, "aw"
root:                           # the top-level table, at 0x80100000
        .org  root + 0x100*4    # entry 0x100 = VPN[1] of 0x40000000
        .word (0x80101000 >> 2) | V         # no R W X: points to the next table
        .org  root + 0x200*4    # entry 0x200: RAM's first 4 MB to itself (the code)
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
level0:                         # the second-level table for 0x40000000.., at 0x80101000
        .word (0x80102000 >> 2) | V|R|W     # entry 0 = VPN[0] of 0x40000000: -> 0x80102000
        .org  level0 + 4096
page:                           # the page itself, at 0x80102000
        .org  page + 4096
