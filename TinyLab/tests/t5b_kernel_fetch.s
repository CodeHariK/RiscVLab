# T5b (5): the kernel never runs user code. 0x00400000.. is a user
# megapage over the same physical memory as the kernel's code, with X;
# even with SUM set, a jump there is an instruction page fault.
# expect: stopped: instruction page fault at pc=00400000
# expect: scause=0000000c stval=00400000

        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run as code
        .equ  U, 0x10           # a user page

        .text
        .globl _start
_start:
        li    t0, 0x80080100
        csrw  satp, t0
        sfence.vma
        li    t0, 1 << 18
        csrs  sstatus, t0       # SUM on: only reads and writes, never code
        li    t0, 0x00400000
        jr    t0                # a user page, R X U: instruction page fault
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x001*4    # entry 1: user megapage over the kernel's code
        .word (0x80000000 >> 2) | V|R|X|U
        .org  root + 0x200*4    # the kernel's code (no U)
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
