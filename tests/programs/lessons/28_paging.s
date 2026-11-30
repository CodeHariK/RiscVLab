# Lesson 28: Paging
# The kernel builds a page table, turns on Sv39 paging with satp, and runs a program at virtual addresses. The hart sets the A and D bits as the program uses its pages, and a page fault on an unmapped page is answered by mapping one on demand.
# Expect: exit 5
# Docs: paging, sv39, pte, satp, sfence.vma, Store_Page_Fault, medeleg
#
# Three levels, as in lesson 25, and now the program never sees a real
# address: every address it uses goes through the page table the kernel
# built. It runs at virtual 0x1000, its data is at virtual 0x2000, and it
# doesn't know (or care) where those pages really are in RAM.
#
# The kernel's page table, three tables of 512 entries (docs: sv39):
#
#   root                level1              level0
#   [0] -> level1  -->  [0] -> level0  -->  [1] user_code  R X U     virtual 0x1000
#   [2] 0x80000000                          [2] user_data  R W U     virtual 0x2000
#       R W X (1 GiB)                       [3] (nothing)            virtual 0x3000
#
# - root[2] maps virtual 0x80000000 - 0xbfffffff to the same physical
#   addresses, as one 1 GiB page: the kernel's own code and data. The
#   instruction after `csrw satp` is fetched through the page table, so
#   the kernel must be mapped where it already runs, or turning paging on
#   would pull the floor from under it. It has no U: only the kernel may
#   use it. A and D are already set (nothing will watch them).
# - root[0] -> level1[0] -> level0: the program's pages, 4 KiB each,
#   with U. The code page has R X (read and run, not write); the data
#   page R W. Their A and D start clear: the hart sets them (lesson 28's
#   point, docs: pte).
# - level0[3] is 0 (V = 0): nothing at virtual 0x3000, until the program
#   touches it.
#
# A virtual address picks one entry per level with 9 bits each:
#
#   0x2008 = VPN[2] 0 | VPN[1] 0 | VPN[0] 2 | offset 0x008
#            root[0]    level1[0]  level0[2]   + 8 into user_data
#
# In this build the pages fall at user_code 0x80001000, root 0x80002000,
# level1 0x80003000, level0 0x80004000, user_data 0x80005000 and spare
# 0x80006000 (the Paging tab shows them as the program runs). So the walk
# for the sd to 0x2008 reads, one entry per level, at table + VPN * 8:
#
#   root[0]    at 0x80002000 = 0x20000c01  V: next table 0x80003 * 4096
#   level1[0]  at 0x80003000 = 0x20001001  V: next table 0x80004000
#   level0[2]  at 0x80004010 = 0x20001417  U W R V (+ A from the ld)
#              -> the page 0x80005000, + 0x008 = physical 0x80005008
#
# The program:
#   ld   from 0x2000      the walk sets A in level0[2]: the page was used
#   sd   to 0x2008        sets D in level0[2]: the page was written
#   sd   to 0x3000        level0[3] has V = 0: Store_Page_Fault, delegated
#                         to the kernel, which maps the spare page there,
#                         runs sfence.vma and returns to the same store
#                         (sepc still points at it), which now works
#   ld   from 0x3000      reads it back, through the new entry
#   ecall                 exit
#
# Why the program uses li, not la: la works out an address relative to
# the pc (auipc), and the program's pc is virtual (0x1000), while the
# labels are where it was linked. user_code is linked at its physical
# page, so la would give a wrong address. The program names its virtual
# addresses directly. The kernel and firmware can use la: virtual and
# physical are the same for them.
#
# Registers: a0 the number the program works on, a1 and a2 its two
# virtual addresses, a3 what it reads back; s3 counts the page faults the
# kernel handled. The handlers use t0 and t1, so the program doesn't.
#
# Watch the Paging tab at each ld and sd: the walk, level by level, and
# "this step sets A" / "sets A and D". At the sd to 0x3000 the walk stops
# at level 0 with V = 0. The Disassembly tab follows the virtual pc into
# user_code ("pc 0x1004 is virtual: physical ..."); the Steps tab gives
# each step's physical addresses and the bits it set.

    .section .text
    .globl _start
_start:                         # machine mode (the firmware), as after reset
    la    t0, machine_trap
    csrw  mtvec, t0
    la    t0, kernel_trap
    csrw  stvec, t0             # physical, and the same virtual address once
                                # paging is on (root[2] maps it to itself)
    li    t0, 0xb100            # bits 8, 12, 13, 15: user ecall and the
    csrw  medeleg, t0           # three page faults go to the kernel
    li    t0, 0x1800
    csrc  mstatus, t0           # MPP = 00
    li    t0, 0x800
    csrs  mstatus, t0           # MPP = 01: mret goes to supervisor mode
    la    t0, kernel_main
    csrw  mepc, t0
    mret

kernel_main:                    # supervisor mode, paging still off (Bare)
    # An entry that points to a table: the table's page number (its
    # address / 4096) in bits 53..10, and V. (pte = (address >> 12) << 10.)
    la    t1, root
    la    t0, level1
    srli  t0, t0, 12
    slli  t0, t0, 10
    ori   t0, t0, 0x01          # V: points to level1 (no R W X: a pointer)
    sd    t0, 0(t1)             # root[0]
    li    t0, 0x200000cf        # 0x80000000 >> 12 << 10 = 0x20000000, plus
    sd    t0, 16(t1)            # D A - - X W R V: root[2], the 1 GiB page

    la    t1, level1
    la    t0, level0
    srli  t0, t0, 12
    slli  t0, t0, 10
    ori   t0, t0, 0x01          # V: points to level0
    sd    t0, 0(t1)             # level1[0]

    la    t1, level0
    la    t0, user_code
    srli  t0, t0, 12
    slli  t0, t0, 10
    ori   t0, t0, 0x1b          # U X R V: the program may read and run it
    sd    t0, 8(t1)             # level0[1]: virtual 0x1000
    la    t0, user_data
    srli  t0, t0, 12
    slli  t0, t0, 10
    ori   t0, t0, 0x17          # U W R V: read and write
    sd    t0, 16(t1)            # level0[2]: virtual 0x2000

    # Paging on: satp = mode 8 (Sv39) in bits 63..60, and the root's page
    # number. From the next fetch on, every address is virtual.
    la    t0, root
    srli  t0, t0, 12
    li    t1, 8
    slli  t1, t1, 60
    or    t0, t0, t1
    csrw  satp, t0
    sfence.vma                  # forget any old translations (none here)

    li    t0, 0x100
    csrc  sstatus, t0           # SPP = 0: sret goes to user mode
    li    t0, 0x1000
    csrw  sepc, t0              # ... at virtual 0x1000: user_code
    sret

    .balign 4                   # stvec's low 2 bits are its mode
kernel_trap:                    # supervisor mode, paging on
    csrr  t0, scause
    li    t1, 15
    beq   t0, t1, kernel_map    # Store_Page_Fault
    ecall                       # the program's exit (8): up to the firmware (9)

kernel_map:                     # demand paging: map the page that faulted
    csrr  t0, stval             # the virtual address: 0x3000
    li    t1, 0x3000
    bne   t0, t1, kernel_bad    # only this page may be mapped on demand
    la    t1, level0            # the kernel's own virtual = physical
    la    t0, spare
    srli  t0, t0, 12
    slli  t0, t0, 10
    ori   t0, t0, 0x17          # U W R V
    sd    t0, 24(t1)            # level0[3]: virtual 0x3000 -> spare
    sfence.vma                  # the table changed: forget old translations
    addi  s3, s3, 1             # one more fault handled
    sret                        # sepc is still the store: it runs again

kernel_bad:
    ebreak                      # not delegated: machine mode stops here

    .balign 4                   # mtvec's low 2 bits are its mode
machine_trap:                   # machine mode: physical addresses, no paging
    addi  t0, a0, -42
    seqz  t0, t0                # 1: the program's answer, 32 + 10
    addi  t1, a3, -42
    seqz  t1, t1                # 1: it read 42 back from virtual 0x3000
    add   t0, t0, t1
    addi  t1, s3, -1
    seqz  t1, t1                # 1: exactly one page fault
    add   t0, t0, t1
    la    t1, level0
    ld    t1, 16(t1)            # level0[2], the data page's entry
    andi  t1, t1, 0xc0          # D and A
    addi  t1, t1, -0xc0
    seqz  t1, t1                # 1: the hart set both
    add   t0, t0, t1
    la    t1, spare
    ld    t1, 0(t1)             # the spare page, physically
    addi  t1, t1, -42
    seqz  t1, t1                # 1: the store to virtual 0x3000 landed there
    add   a0, t0, t1            # a0 = 5
    csrw  mtvec, zero           # no handler, so ebreak stops the machine
    ebreak

    # The program, on a page of its own: the kernel maps this page at
    # virtual 0x1000. Only li, no la (see above). .balign fills the gap up
    # to the page with nops (addi zero, zero, 0): the Disassembly tab
    # shows them before user_code.
    .balign 4096
user_code:                      # user mode, virtual 0x1000
    li    a1, 0x2000
    ld    a0, 0(a1)             # 32; sets A in the data page's entry
    addi  a0, a0, 10            # 42
    sd    a0, 8(a1)             # sets D
    li    a2, 0x3000
    sd    a0, 0(a2)             # nothing mapped: Store_Page_Fault, then again
    ld    a3, 0(a2)             # 42, through the entry the kernel added
    li    a7, 93                # system call 93: exit
    ecall

    .section .data
    .balign 4096
root:   .space 4096             # each table is one page: 512 entries of 8 bytes
level1: .space 4096
level0: .space 4096
user_data:                      # virtual 0x2000
    .dword 32
    .balign 4096
spare:  .space 4096             # mapped at virtual 0x3000 on demand
