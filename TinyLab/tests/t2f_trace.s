# T2f: --trace prints each instruction after it runs: pc, the bits, its
# text (as objdump -M no-aliases writes it), and the register or memory
# it changed (only the bytes stored).
# args: --trace
# expect: 80000000 02a00513 addi a0,zero,42               a0=0000002a
# expect: 80000004 fea12e23 sw a0,-4(sp)                  [81fffffc]=0000002a
# expect: 80000008 fea10e23 sb a0,-4(sp)                  [81fffffc]=2a
# expect: 8000000c 00100073 ebreak
# expect: stopped: breakpoint at pc=8000000c after 4 steps
        .text
        .globl _start
_start:
        li    a0, 42            # addi a0, zero, 42: a0 changes
        sw    a0, -4(sp)        # 4 bytes stored just below the top of RAM
        sb    a0, -4(sp)        # 1 byte
        ebreak                  # nothing changes
