#!/bin/sh
# Compares tinyemu's disassembler with objdump's, for each program: every
# instruction objdump lists (`objdump -d -M no-aliases`) must have the
# same text in `tinyemu --disasm`. Words that aren't 4-byte instructions
# (data, which objdump shows as 2-byte pieces) are left out.
#
#   compare_disasm.sh <tinyemu> <objdump> <program.elf>...
emulator=$1
objdump=$2
shift 2
status=0
for elf in "$@"; do
    name=$(basename "$elf" .elf)
    "$emulator" "$elf" --disasm > /tmp/tinylab_mine.$$
    "$objdump" -d -M no-aliases "$elf" | awk -F'\t' '/^ +[0-9a-f]+:\t/ {
        address = $1; gsub(/[ :]/, "", address)
        bits = $2; gsub(/ /, "", bits)
        if (length(bits) != 8) next          # a 2-byte piece: data
        text = $3
        if ($4 != "") text = text " " $4
        sub(/ #.*/, "", text)
        sub(/ <.*/, "", text)
        print address, bits, text
    }' > /tmp/tinylab_objdump.$$
    # Each objdump line must be in tinyemu's listing, the same.
    missing=$(grep -vxFf /tmp/tinylab_mine.$$ /tmp/tinylab_objdump.$$)
    if [ -z "$missing" ]; then
        echo "PASS disasm $name"
    else
        echo "FAIL disasm $name: objdump has, tinyemu doesn't:"
        printf '%s\n' "$missing" | head -5
        status=1
    fi
    rm -f /tmp/tinylab_mine.$$ /tmp/tinylab_objdump.$$
done
exit $status
