# T5a: what the page table refuses: a page fault, scause 12 (fetch), 13
# (load) or 15 (store), with the virtual address in stval. RAM is mapped
# to itself; a second-level table maps three pages at 0x40000000: page 0
# read-only, page 1 read and write (no X), page 2 not valid. The handler
# notes each fault and goes on. A load that crosses from page 0 into
# page 1 works: each byte is translated (the pages are apart in RAM).
# expect: s2=0000000d
# expect: s3=50000000
# expect: s4=0000000f
# expect: s5=40000000
# expect: s6=0000000c
# expect: s7=40001000
# expect: s8=0000000d
# expect: s9=40002000
# expect: s10=bbbbaaaa
# expect: s11=00000004
# expect: stopped: breakpoint

        .equ  V, 0x1
        .equ  R, 0x2
        .equ  W, 0x4
        .equ  X, 0x8

        .text
        .globl _start
_start:
        la    t0, handler
        csrw  stvec, t0
        la    s0, root
        li    t0, 0x80000000    # RAM to itself, eight megapages (as t5a_paging)
        li    t1, 8
1:      srli  t2, t0, 22
        slli  t2, t2, 2
        add   t2, s0, t2
        srli  t3, t0, 12
        slli  t3, t3, 10
        ori   t3, t3, V|R|W|X
        sw    t3, 0(t2)
        li    t4, 0x400000
        add   t0, t0, t4
        addi  t1, t1, -1
        bnez  t1, 1b

        la    s1, level0        # 0x40000000's 4 MB: the second-level table
        li    t0, 0x40000000
        srli  t2, t0, 22
        slli  t2, t2, 2
        add   t2, s0, t2
        srli  t3, s1, 12
        slli  t3, t3, 10
        ori   t3, t3, V
        sw    t3, 0(t2)
        la    t5, page0         # entry 0: 0x40000000 -> page0, read only
        srli  t3, t5, 12
        slli  t3, t3, 10
        ori   t3, t3, V|R
        sw    t3, 0(s1)
        la    t5, page1         # entry 1: 0x40001000 -> page1, read and write, no X
        srli  t3, t5, 12
        slli  t3, t3, 10
        ori   t3, t3, V|R|W
        sw    t3, 4(s1)         # entry 2 (0x40002000) stays 0: not valid

        la    t5, page0         # page0's last 2 bytes and page1's first 2,
        li    t6, 4094          # written before paging, by their own addresses
        add   t5, t5, t6        # (4094 is too big for an offset: -2048..2047)
        li    t1, 0xaaaa
        sh    t1, 0(t5)
        la    t5, page1
        li    t1, 0xbbbb
        sh    t1, 0(t5)

        srli  t0, s0, 12        # paging on
        li    t1, 0x80000000
        or    t0, t0, t1
        csrw  satp, t0
        sfence.vma

        li    t0, 0x50000000
        lw    t1, 0(t0)         # nothing mapped there: load page fault (13)
        li    t0, 0x40000000
        sw    t1, 0(t0)         # page 0 is read-only: store page fault (15)
        li    t0, 0x40001000
        jalr  ra, 0(t0)         # page 1 can't run: instruction page fault (12)
        li    t0, 0x40002000
        lw    t1, 0(t0)         # page 2 isn't valid: load page fault (13)
        li    t0, 0x40000ffe
        lw    s10, 0(t0)        # across pages 0 and 1: 0xaaaa, then 0xbbbb

        la    t0, seen          # what the handler noted
        lw    s2, 0(t0)
        lw    s3, 4(t0)
        lw    s4, 8(t0)
        lw    s5, 12(t0)
        lw    s6, 16(t0)
        lw    s7, 20(t0)
        lw    s8, 24(t0)
        lw    s9, 28(t0)
        lw    s11, count
        csrw  stvec, zero
        ebreak

handler:                        # notes scause and stval, then goes on
        la    t2, count
        lw    t3, 0(t2)
        la    t4, seen
        slli  t5, t3, 3         # 8 bytes per fault
        add   t4, t4, t5
        csrr  t5, scause
        sw    t5, 0(t4)
        csrr  t6, stval
        sw    t6, 4(t4)
        addi  t3, t3, 1
        sw    t3, 0(t2)
        li    t6, 12
        beq   t5, t6, 1f
        lw    t0, 0(sp)         # a load or store: skip it (pc + 4)
        addi  t0, t0, 4
        sw    t0, 0(sp)
        sret
1:      lw    t0, 4(sp)         # a fetch: the jump's target can't run; back to
        sw    t0, 0(sp)         # where it was called from (the saved ra)
        sret

        .data
count:  .word 0
seen:   .space 32

        .bss
        .balign 4096
root:   .space 4096
level0: .space 4096
page0:  .space 4096
page1:  .space 4096
