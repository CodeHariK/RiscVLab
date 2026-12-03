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

        .equ SYS_fork,    1
        .equ SYS_exit,    2
        .equ SYS_wait,    3
        .equ SYS_pipe,    4
        .equ SYS_read,    5
        .equ SYS_kill,    6
        .equ SYS_fstat,   8
        .equ SYS_chdir,   9
        .equ SYS_dup,    10
        .equ SYS_getpid, 11
        .equ SYS_sbrk,   12
        .equ SYS_pause,  13
        .equ SYS_uptime, 14
        .equ SYS_open,   15
        .equ SYS_write,  16
        .equ SYS_mknod,  17
        .equ SYS_unlink, 18
        .equ SYS_link,   19
        .equ SYS_mkdir,  20
        .equ SYS_close,  21
        .equ SBRK_LAZY,  2
        .equ O_RDONLY,   0x000
        .equ O_RDWR,     0x002
        .equ O_CREATE,   0x200
        .equ CONSOLE,    1      # the console's major device number
        .equ T_FILE,     2      # an inode type (fstat's st.type)
        # The lengths of the strings at the end (li can't use labels below).
        .equ HELLO_LEN, 22   # "hello from user space\n"
        .equ TYPED_LEN, 11   # "you typed: "
        .equ PREFIX_LEN, 6   # "file: ", "pipe: "

        .section .rodata.initcode, "a"
        .globl initcode
        .globl initcode_end
        .p2align 2
initcode:
        # Room on the stack (sp starts at the top of the page) for a
        # child's exit status.
        addi sp, sp, -16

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

        # fork(): a child that sleeps a tick and exits with status 7.
        li a7, SYS_fork
        ecall
        bnez a0, waitchild1
        li a0, 1
        li a7, SYS_pause
        ecall
        li a0, 7
        li a7, SYS_exit
        ecall
waitchild1:
        # wait(&status): the child's pid, and status 7.
        mv s1, a0
        mv a0, sp
        li a7, SYS_wait
        ecall
        bne a0, s1, fail
        lw t0, 0(sp)
        li t1, 7
        bne t0, t1, fail

        # fork(): a child that sleeps for ever, until it is killed.
        li a7, SYS_fork
        ecall
        bnez a0, killchild2
sleeper:
        li a0, 10
        li a7, SYS_pause
        ecall
        j sleeper
killchild2:
        # Let it get to sleep (pause(1)), kill(pid) it: it wakes, and
        # exits with -1 on its way back to user mode. wait: its pid and -1.
        mv s1, a0
        li a0, 1
        li a7, SYS_pause
        ecall
        mv a0, s1
        li a7, SYS_kill
        ecall
        mv a0, sp
        li a7, SYS_wait
        ecall
        bne a0, s1, fail
        lw t0, 0(sp)
        li t1, -1
        bne t0, t1, fail

        # wait(0) with no children left: -1.
        li a0, 0
        li a7, SYS_wait
        ecall
        li t1, -1
        bne a0, t1, fail

        # The console, as init does: open("console") fails the first
        # time (fs.img has none), so mknod makes the device file, and the
        # second open gives fd 0. dup(0) twice makes 1 and 2, the
        # standard output and error.
        lla a0, console_path
        li a1, O_RDWR
        li a7, SYS_open
        ecall
        bgez a0, fail
        lla a0, console_path
        li a1, CONSOLE
        li a2, 0
        li a7, SYS_mknod
        ecall
        bnez a0, fail
        lla a0, console_path
        li a1, O_RDWR
        li a7, SYS_open
        ecall
        bnez a0, fail
        li a0, 0
        li a7, SYS_dup
        ecall
        li t1, 1
        bne a0, t1, fail
        li a0, 0
        li a7, SYS_dup
        ecall
        li t1, 2
        bne a0, t1, fail

        # write(1, hello, 22)
        li a0, 1
        lla a1, hello
        li a2, HELLO_LEN
        li a7, SYS_write
        ecall
        li t1, HELLO_LEN
        bne a0, t1, fail

        # read(0, buf, 64): a line typed on the console, into 64 bytes of
        # stack; then write(1, "you typed: ") and the line back.
        addi sp, sp, -64
        li a0, 0
        mv a1, sp
        li a2, 64
        li a7, SYS_read
        ecall
        blez a0, fail
        mv s1, a0
        li a0, 1
        lla a1, typed
        li a2, TYPED_LEN
        li a7, SYS_write
        ecall
        li a0, 1
        mv a1, sp
        mv a2, s1
        li a7, SYS_write
        ecall

        # close(2); then write(2, ...) fails: -1.
        li a0, 2
        li a7, SYS_close
        ecall
        bnez a0, fail
        li a0, 2
        lla a1, hello
        li a2, 1
        li a7, SYS_write
        ecall
        li t1, -1
        bne a0, t1, fail

        # A file on the disk: mkdir("/dir"), chdir("/dir"), and "f" in
        # it: open("f", O_CREATE | O_RDWR) gets fd 2 (close freed it),
        # write(hello), close.
        lla a0, dir_path
        li a7, SYS_mkdir
        ecall
        bnez a0, fail
        lla a0, dir_path
        li a7, SYS_chdir
        ecall
        bnez a0, fail
        lla a0, f_path
        li a1, O_CREATE | O_RDWR
        li a7, SYS_open
        ecall
        bltz a0, fail
        mv s2, a0
        mv a0, s2
        lla a1, hello
        li a2, HELLO_LEN
        li a7, SYS_write
        ecall
        li t1, HELLO_LEN
        bne a0, t1, fail
        mv a0, s2
        li a7, SYS_close
        ecall

        # link("f", "/g"), unlink("f"): the file is only /g now, and
        # open("f") fails.
        lla a0, f_path
        lla a1, g_path
        li a7, SYS_link
        ecall
        bnez a0, fail
        lla a0, f_path
        li a7, SYS_unlink
        ecall
        bnez a0, fail
        lla a0, f_path
        li a1, O_RDONLY
        li a7, SYS_open
        ecall
        bgez a0, fail

        # open("/g"): fstat says a file of 22 bytes (Stat: type at 8,
        # size at 16); read them and write "file: " and them.
        lla a0, g_path
        li a1, O_RDONLY
        li a7, SYS_open
        ecall
        bltz a0, fail
        mv s2, a0
        addi sp, sp, -32
        mv a0, s2
        mv a1, sp
        li a7, SYS_fstat
        ecall
        bnez a0, fail
        lh t0, 8(sp)
        li t1, T_FILE
        bne t0, t1, fail
        ld t0, 16(sp)
        li t1, HELLO_LEN
        bne t0, t1, fail
        addi sp, sp, 32
        mv a0, s2
        mv a1, sp
        li a2, 64
        li a7, SYS_read
        ecall
        li t1, HELLO_LEN
        bne a0, t1, fail
        lla a1, file_prefix
        jal ra, print_line
        mv a0, s2
        li a7, SYS_close
        ecall

        # unlink("/g"); chdir("/"), unlink("/dir"): empty, so it goes.
        lla a0, g_path
        li a7, SYS_unlink
        ecall
        bnez a0, fail
        lla a0, root_path
        li a7, SYS_chdir
        ecall
        bnez a0, fail
        lla a0, dir_path
        li a7, SYS_unlink
        ecall
        bnez a0, fail

        # A pipe: pipe(&fds) gives fds 2 (read) and 3 (write), as two
        # 32-bit ints; write hello into it, close the write end, read:
        # hello, then 0 (the end). Write "pipe: " and what came out.
        addi sp, sp, -16
        mv a0, sp
        li a7, SYS_pipe
        ecall
        bnez a0, fail
        lw s3, 0(sp)
        lw s4, 4(sp)
        addi sp, sp, 16
        mv a0, s4
        lla a1, hello
        li a2, HELLO_LEN
        li a7, SYS_write
        ecall
        li t1, HELLO_LEN
        bne a0, t1, fail
        mv a0, s4
        li a7, SYS_close
        ecall
        mv a0, s3
        mv a1, sp
        li a2, 64
        li a7, SYS_read
        ecall
        li t1, HELLO_LEN
        bne a0, t1, fail
        lla a1, pipe_prefix
        jal ra, print_line
        mv a0, s3
        mv a1, sp
        li a2, 64
        li a7, SYS_read
        ecall
        bnez a0, fail
        mv a0, s3
        li a7, SYS_close
        ecall

        # Then sleep, a second at a time, for ever.
forever:
        li a0, 10
        li a7, SYS_pause
        ecall
        j forever

        # Writes the 6-byte prefix at a1, then the 22 bytes at sp, to fd 1.
print_line:
        li a0, 1
        li a2, PREFIX_LEN
        li a7, SYS_write
        ecall
        li a0, 1
        mv a1, sp
        li a2, HELLO_LEN
        li a7, SYS_write
        ecall
        ret

        # Something came back wrong: init exits, and the kernel panics
        # ("init exiting").
fail:
        li a0, 1
        li a7, SYS_exit
        ecall

hello:
        .ascii "hello from user space\n"
hello_end:
        .if hello_end - hello != HELLO_LEN
        .error "HELLO_LEN"
        .endif
typed:
        .ascii "you typed: "
typed_end:
        .if typed_end - typed != TYPED_LEN
        .error "TYPED_LEN"
        .endif
file_prefix:
        .ascii "file: "
pipe_prefix:
        .ascii "pipe: "
console_path:
        .asciz "console"
dir_path:
        .asciz "/dir"
f_path:
        .asciz "f"
g_path:
        .asciz "/g"
root_path:
        .asciz "/"
initcode_end:
