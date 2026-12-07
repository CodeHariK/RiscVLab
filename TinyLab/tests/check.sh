#!/bin/sh
# Runs each test program on tinyemu and checks its output against the
# "# expect:" lines in its source: each must appear in the output. A
# "# args:" line gives tinyemu options for that test (--trace).
#
#   check.sh <tinyemu> <build dir> <test.s>...
emulator=$1
build=$2
shift 2
status=0
for source in "$@"; do
    name=$(basename "$source" .s)
    args=$(sed -n 's/^# args: //p' "$source")
    output=$("$emulator" "$build/$name.elf" $args 2>&1)
    failed=0
    grep '^# expect: ' "$source" | sed 's/^# expect: //' | while IFS= read -r line; do
        printf '%s\n' "$output" | grep -qF -- "$line" || { echo "FAIL $name: no \"$line\""; exit 1; }
    done || failed=1
    if [ $failed = 0 ]; then
        echo "PASS $name"
    else
        status=1
        printf '%s\n' "$output"
    fi
done
exit $status
