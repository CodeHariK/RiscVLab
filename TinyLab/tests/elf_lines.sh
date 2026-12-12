#!/bin/sh
# Writes the .lines file the debugger's Source tab reads: which line of
# the source each instruction came from, out of the ELF's DWARF line
# table (the assembler's -g writes it).
#
#   elf_lines.sh <elf> <source.s> > program.lines
#
#   source /path/to/TinyLab/tests/t3c_iret.s
#   80000000 19          <- instruction address (hex), source line
#   80000008 20
#
# A line that makes several instructions (la, li with a big value) is
# listed once, at its first. RiscVLab's format (tests/elf_lines.sh there),
# which also allows many files, each starting with its "source" line:
# TinyOS's C will need that.

elf=$1
source=$2
echo "source $(cd "$(dirname "$source")" && pwd)/$(basename "$source")"
${OBJDUMP:-riscv64-elf-objdump} --dwarf=decodedline "$elf" | awk '
    $2 ~ /^[0-9]+$/ && $3 ~ /^0x/ { sub(/^0x/, "", $3); print $3, $2 }
'
