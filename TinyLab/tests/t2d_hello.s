# T2d: print a string through the UART, a byte at a time.
# expect: hello from TinyLab
# expect: stopped: breakpoint

        .equ  UART_DATA, 0xF0002000

        .text
        .globl _start
_start:
        la    a0, message
        li    t0, UART_DATA
next:   lbu   t1, 0(a0)         # the next byte of the string
        beqz  t1, done          # 0: its end
        sw    t1, 0(t0)         # send it
        addi  a0, a0, 1
        j     next
done:   ebreak

message:
        .asciz "hello from TinyLab\n"
