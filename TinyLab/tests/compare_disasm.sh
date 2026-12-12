#!/bin/sh
# Compares tinyemu's disassembler with objdump's, for each program, both
# ways of writing it: every instruction `objdump -d -M no-aliases` lists
# must have the same text in `tinyemu --disasm`, and every one plain
# `objdump -d` lists (shorthand: mv, li, ret, ...) the same as in
# `tinyemu --disasm --short`. Words that aren't 4-byte instructions
# (data, which objdump shows as 2-byte pieces) are left out.
#
#   compare_disasm.sh <tinyemu> <objdump> <program.elf>...
emulator=$1
objdump=$2
shift 2

# compare <elf> <name> <tinyemu option> <objdump option>
compare() {
    "$emulator" "$1" --disasm $3 > /tmp/tinylab_mine.$$
    "$objdump" -d $4 "$1" | awk -F'\t' '/^ +[0-9a-f]+:\t/ {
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
    rm -f /tmp/tinylab_mine.$$ /tmp/tinylab_objdump.$$
    if [ -z "$missing" ]; then
        echo "PASS disasm $2"
        return 0
    fi
    echo "FAIL disasm $2: objdump has, tinyemu doesn't:"
    printf '%s\n' "$missing" | head -5
    return 1
}

status=0
for elf in "$@"; do
    name=$(basename "$elf" .elf)
    compare "$elf" "$name" "" "-M no-aliases" || status=1
    compare "$elf" "$name (short)" "--short" "" || status=1
done
exit $status
