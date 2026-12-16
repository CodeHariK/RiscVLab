# T5a, one idea at a time (5): a jump into a page without X: data, not
# code. The jump itself is fine; fetching the instruction there is an
# instruction page fault, scause 12, pc and stval its address.
# expect: stopped: instruction page fault at pc=40000000
# expect: scause=0000000c stval=40000000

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
        li    t0, 0x40000000
        jr    t0                # to 0x40000000: R and W, but no X
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x100*4
        .word (0x80101000 >> 2) | V
        .org  root + 0x200*4
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
level0:
        .word (0x80102000 >> 2) | V|R|W     # no X
        .org  level0 + 4096
page:
        .org  page + 4096
