#!/bin/sh
# Builds stock xv6 (fetched by fetch.sh into src/) with its own Makefile:
# the kernel (src/kernel/kernel, an ELF starting at 0x80000000) and the
# file system image with the user programs (src/fs.img, 2000 blocks of
# 1024 bytes). Nothing in xv6 is changed. Its Makefile finds the
# riscv64-elf- toolchain itself; mkfs is built with the host's cc.
#
#   build.sh             then: rvemu src/kernel/kernel --disk src/fs.img --console
#                        (xv6's shell in your terminal; Ctrl-A x quits)
#
# xv6 is built for one hart here only in the sense that the emulator has
# one: NCPU (kernel/param.h) stays 8, and the other seven never start.

set -e
cd "$(dirname "$0")"
if [ ! -d src/.git ]; then
    echo "xv6 isn't fetched yet: run tests/xv6/fetch.sh first" >&2
    exit 1
fi
make -C src kernel/kernel fs.img

# kernel/kernel.lines, for the debugger's Source view (rvdbg reads it
# beside the kernel): which line of which C file each instruction came
# from, out of the DWARF line table that xv6's -ggdb put in the ELF.
sh ../elf_lines.sh src/kernel/kernel "$(pwd)/src" > src/kernel/kernel.lines
echo "built $(pwd)/src/kernel/kernel (and kernel.lines) and $(pwd)/src/fs.img"
