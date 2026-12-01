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
# from, out of the DWARF line table that xv6's -ggdb put in the ELF (the
# same as tests/programs/Makefile does for the lessons, with many files).
# objdump names a file on a line of its own ending in ":", before the
# rows from it: the compile unit's file by its bare name ("start.c:"),
# others with their folder ("kernel/riscv.h:"); xv6 builds with
# -ffile-prefix-map, so folders are from src/. Each becomes a
# "source <absolute path>" line; each row "<address> <line>".
root=$(pwd)/src
riscv64-elf-objdump --dwarf=decodedline src/kernel/kernel | awk -v root="$root" '
    /:$/ && !/^Contents/ && !/file format/ {
        name = substr($0, 1, length($0) - 1)
        sub(/^CU: /, "", name)
        sub(/^\.\//, "", name)
        path = index(name, "/") ? root "/" name : root "/kernel/" name
        if (path != current) { print "source " path; current = path }
        next
    }
    $2 ~ /^[0-9]+$/ && $3 ~ /^0x/ { sub(/^0x/, "", $3); print $3, $2 }
' > src/kernel/kernel.lines
echo "built $(pwd)/src/kernel/kernel (and kernel.lines) and $(pwd)/src/fs.img"
