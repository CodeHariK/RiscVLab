# T5a, one idea at a time (6): a load across two pages (loads may be
# misaligned). 0x40000ffe..0x40001001 is the last 2 bytes of one page and
# the first 2 of the next, and the two pages are apart in RAM (0x80103000
# comes before 0x80102000 here): the CPU translates each part, two walks.
# expect: s2=bbbbaaaa
# expect: stopped: breakpoint

        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run as code

        .text
        .globl _start
_start:
        li    t0, 0x80080100
        csrw  satp, t0
        sfence.vma
        li    t0, 0x40000ffe
        lw    s2, 0(t0)         # 0xaaaa from the first page, 0xbbbb from the second
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x100*4
        .word (0x80101000 >> 2) | V
        .org  root + 0x200*4
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
level0:
        .word (0x80103000 >> 2) | V|R       # entry 0: 0x40000000 -> 0x80103000
        .word (0x80102000 >> 2) | V|R       # entry 1: 0x40001000 -> 0x80102000
        .org  level0 + 4096
page_b:                         # at 0x80102000: virtual 0x40001000's page
        .half 0xbbbb
        .org  page_b + 4096
page_a:                         # at 0x80103000: virtual 0x40000000's page
        .org  page_a + 4094
        .half 0xaaaa
