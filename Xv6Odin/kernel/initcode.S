        # The first user program, until there is a file system to load
        # /init from (O7): copied into page 0 of pid 1's memory by
        # userinit (uvmfirst), and run there in user mode.
        #
        # It is assembled into the kernel (read-only data, between
        # `initcode` and `initcode_end`) but runs at virtual address 0, so
        # it may use only pc-relative code: li, branches, jumps.
        #
        # A system call: the number in a7, arguments in a0, a1, ...; ecall;
        # the result comes back in a0 (kernel/syscall.odin).

        .equ SYS_getpid, 11
        .equ SYS_sbrk,   12
        .equ SYS_pause,  13
        .equ SYS_uptime, 14
        .equ SBRK_LAZY,  2

        .section .rodata.initcode, "a"
        .globl initcode
        .globl initcode_end
        .p2align 2
initcode:
        # getpid(): 1
        li a7, SYS_getpid
        ecall

        # sbrk(4096, lazy): a page more of memory, which only gets a
        # physical page when it is first used. Returns the old end: 0x1000.
        li a0, 4096
        li a1, SBRK_LAZY
        li a7, SYS_sbrk
        ecall

        # Use it: the store faults (scause 15), vmfault maps a zeroed page,
        # and the store runs again. Read it back.
        mv t0, a0
        li t1, 42
        sd t1, 0(t0)
        ld t2, 0(t0)

        # uptime(), pause(2), uptime(): two ticks later
        li a7, SYS_uptime
        ecall
        li a0, 2
        li a7, SYS_pause
        ecall
        li a7, SYS_uptime
        ecall

        # Then sleep, a second at a time, for ever (exit comes in O6c).
forever:
        li a0, 10
        li a7, SYS_pause
        ecall
        j forever
initcode_end:
