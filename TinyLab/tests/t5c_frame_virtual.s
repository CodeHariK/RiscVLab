# T5c (4): the trap frame at a virtual address. The kernel's stack is at
# virtual 0x40001000, a page whose memory is physical 0x80102000. An
# ecall pushes its frame below sp: at virtual 0x40000f70, physical
# 0x80102f70. The handler finds it through sp and by its physical
# address, then irets (which reads it back through the page table). The
# handler's results go into the frame's s2..s4, so iret restores them.
# expect: s2=40001000
# expect: s3=40001000
# expect: s4=40000f70
# expect: s5=40001000
# expect: s6=200408c7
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
        li    sp, 0x40001000    # the kernel stack: a virtual address
        ecall                   # scause 9: a frame at 0x40000f70
        mv    s5, sp            # back: sp as it was, 0x40001000
        li    t2, 0x80101000
        lw    s6, 0(t2)         # the stack page's entry: A and D (the frame)
        ebreak

handler:                        # sp = the frame, a virtual address
        csrr  t0, scause
        li    t1, 9
        bne   t0, t1, stop
        lw    t1, 8(sp)         # the saved sp, through the page table
        sw    t1, 72(sp)        # -> s2
        li    t2, 0x80102f78
        lw    t1, 0(t2)         # the same word, by its physical address
        sw    t1, 76(sp)        # -> s3
        sw    sp, 80(sp)        # -> s4: where the frame is
        lw    t0, 0(sp)
        addi  t0, t0, 4
        sw    t0, 0(sp)         # back after the ecall
        sret
stop:
        csrw  stvec, zero
        ebreak

        .section .tables, "aw"
root:
        .org  root + 0x100*4
        .word (0x80101000 >> 2) | V
        .org  root + 0x200*4    # the code, the tables and 0x80102000
        .word (0x80000000 >> 2) | V|R|W|X
        .org  root + 4096
level0:
        .word (0x80102000 >> 2) | V|R|W     # 0x40000000: the kernel stack
        .org  level0 + 4096
