# crt0: what runs before main, for the C test programs on the bare
# machine (no OS yet). The machine starts in kernel mode with sp at the
# top of RAM, an empty stack, so all there is to do is call main and
# stop: main's return value is then in a0, for the "// expect:" lines.
# (Linked first, so it is at 0x80000000, where the machine starts. Not
# assembled with -g: the Source tab shows the C file, and has no line
# for these two.)

        .text
        .globl _start
_start:
        call  main
        ebreak
