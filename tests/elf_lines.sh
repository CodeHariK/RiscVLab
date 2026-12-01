#!/bin/sh
# Writes the .lines file the debugger's Source view reads, for a program
# built from many source files (xv6's kernel, Xv6Odin's): which line of
# which file each instruction came from, out of the ELF's DWARF line
# table.
#
#   elf_lines.sh <elf> <source root> > program.lines
#
# objdump --dwarf=decodedline names a file on a line of its own ending in
# ":" (or ":[++]", when the file's folder isn't the compile unit's, as
# with Odin's), before the rows from it: an absolute path as it is; a
# relative one with a folder ("kernel/riscv.h") from <source root>; a bare
# name ("start.c", a compile unit's own file; Odin's "./start.odin") from
# <source root>/kernel. Each
# becomes "source <absolute path>" (written again whenever the file
# changes); each row "<address in hex> <line>". The lessons' .lines have
# one file each (tests/programs/Makefile); the format is the same.

elf=$1
root=$2
riscv64-elf-objdump --dwarf=decodedline "$elf" | awk -v root="$root" '
    (/:$/ || /:\[\+\+\]$/) && !/^Contents/ && !/file format/ {
        name = $0
        sub(/:(\[\+\+\])?$/, "", name)
        sub(/^CU: /, "", name)
        sub(/^\.\//, "", name)
        if (substr(name, 1, 1) == "/") path = name
        else if (index(name, "/")) path = root "/" name
        else path = root "/kernel/" name
        if (path != current) { print "source " path; current = path }
        next
    }
    $2 ~ /^[0-9]+$/ && $3 ~ /^0x/ { sub(/^0x/, "", $3); print $3, $2 }
'
