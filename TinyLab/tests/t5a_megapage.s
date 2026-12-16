# T5a, one idea at a time (1): paging on. The page table is already in
# memory, written by the assembler at 0x80100000 (the .tables section):
# one entry, a 4 MB megapage that maps RAM's first 4 MB to itself. So
# once satp turns paging on, the code goes on running at the same
# addresses: each fetch is now translated (the Paging tab shows the walk).
# expect: s2=00000001
# expect: stopped: breakpoint

        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run as code

        .text
        .globl _start
_start:
        li    t0, 0x80080100    # MODE (bit 31) | the top table's page number (0x80100000 >> 12)
        csrw  satp, t0          # paging on: from the next fetch, addresses are translated
        sfence.vma              # "the tables changed" (no TLB here: nothing to forget)
        li    s2, 1             # still running: 0x800000xx maps to itself
        ebreak

        .section .tables, "aw"
root:                           # the top-level table: 1024 entries, one per 4 MB
        .org  root + 0x200*4    # entry 0x200 = VPN[1] of 0x80000000 (0x80000000 >> 22)
        .word (0x80000000 >> 2) | V|R|W|X   # a megapage: 0x80000000..0x803fffff -> itself
        .org  root + 4096
