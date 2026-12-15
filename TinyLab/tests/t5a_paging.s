# T5a: paging on, in kernel mode. The kernel builds a page table: eight
# 4 MB megapages map RAM to itself (virtual = physical, so the code
# goes on where it is once paging is on), one more maps the devices; and
# a second-level table maps one 4 KB page, at 0x40000000, to a page of
# RAM elsewhere (data). Then satp = MODE | the table's page number, and
# a word stored at 0x40000000 is read back at data's own address.
# expect: paging on
# expect: s2=12345678
# expect: s3=12345678
# expect: s4=00000001
# expect: stopped: breakpoint

        .equ  UART, 0xF0002000
        .equ  V, 0x1            # the entry is valid
        .equ  R, 0x2            # the page may be read
        .equ  W, 0x4            # written
        .equ  X, 0x8            # run

        .text
        .globl _start
_start:
        la    s0, root          # the top-level table: 1024 entries, one per 4 MB

        # 1. RAM (0x80000000..0x82000000) as eight megapages mapped to
        #    themselves. An entry at VPN[1] = address >> 22; it holds the
        #    physical page number (address >> 12) << 10, and the flags.
        li    t0, 0x80000000
        li    t1, 8
1:      srli  t2, t0, 22        # VPN[1]
        slli  t2, t2, 2         # * 4 bytes: the entry's place in the table
        add   t2, s0, t2
        srli  t3, t0, 12        # the physical page number
        slli  t3, t3, 10
        ori   t3, t3, V|R|W|X   # a leaf: RAM holds code and data
        sw    t3, 0(t2)
        li    t4, 0x400000      # the next 4 MB
        add   t0, t0, t4
        addi  t1, t1, -1
        bnez  t1, 1b

        # 2. The devices: one megapage at 0xf0000000, read and write, no X.
        li    t0, 0xf0000000
        srli  t2, t0, 22
        slli  t2, t2, 2
        add   t2, s0, t2
        srli  t3, t0, 12
        slli  t3, t3, 10
        ori   t3, t3, V|R|W
        sw    t3, 0(t2)

        # 3. 0x40000000 -> data, a 4 KB page, through a second-level table:
        #    the top-level entry has V only (no R W X: "the next table").
        la    s1, level0
        li    t0, 0x40000000
        srli  t2, t0, 22
        slli  t2, t2, 2
        add   t2, s0, t2
        srli  t3, s1, 12
        slli  t3, t3, 10
        ori   t3, t3, V
        sw    t3, 0(t2)
        srli  t2, t0, 12        # VPN[0]: (address >> 12) & 0x3ff
        andi  t2, t2, 0x3ff
        slli  t2, t2, 2
        add   t2, s1, t2
        la    t5, data
        srli  t3, t5, 12
        slli  t3, t3, 10
        ori   t3, t3, V|R|W
        sw    t3, 0(t2)

        # 4. Paging on: satp = MODE (bit 31) | the top table's page number.
        srli  t0, s0, 12
        li    t1, 0x80000000
        or    t0, t0, t1
        csrw  satp, t0
        sfence.vma              # "the tables changed": on a machine with a TLB, needed

        # 5. A word through the virtual address, back through the physical.
        li    t0, 0x40000000
        li    t1, 0x12345678
        sw    t1, 0(t0)         # virtual 0x40000000 -> data
        la    t5, data
        lw    s2, 0(t5)         # data's own address (RAM maps to itself): 0x12345678
        lw    s3, 0(t0)         # and through 0x40000000 again
        csrr  t0, satp
        srli  s4, t0, 31        # MODE: 1

        la    t0, message       # printing still works: the devices are mapped
        li    t1, UART
2:      lbu   t2, 0(t0)
        beqz  t2, 3f
        sw    t2, 0(t1)
        addi  t0, t0, 1
        j     2b
3:      ebreak

        .section .rodata
message: .string "paging on\n"

        .bss
        .balign 4096            # page tables and pages start on a 4 KB boundary
root:   .space 4096
level0: .space 4096
data:   .space 4096
