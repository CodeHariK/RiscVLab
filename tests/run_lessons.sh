#!/bin/sh
# Runs every lesson program and checks the exit code its header promises
# ("# Expect: exit N"), and what it prints, if its header says
# ("# Expect output: text": the program's stdout, without the final
# newline), so the lessons keep working as the emulator grows. A lesson
# that reads the UART says what is typed for it ("# Input: text"), given
# to it with --input. A lesson that uses the disk names its image
# ("# Disk: disks/31_virtio_disk.img", in the lessons build dir), given
# with --disk. Also checks that every lesson can be stepped all the way
# back (undo).
#
#   run_lessons.sh <rvemu> <lessons source dir> <lessons build dir> [<rvemu for --check-undo>]
#
# The undo check needs a build that records steps (build/rvemu-check);
# without a fourth argument, <rvemu> is used for it too.

emulator=$1
sources=$2
build=$3
checker=${4:-$1}
status=0

for source in "$sources"/*.s; do
    name=$(basename "$source" .s)
    expected=$(sed -n 's/^# Expect: exit \([0-9]*\).*/\1/p' "$source")
    expected_output=$(sed -n 's/^# Expect output: //p' "$source")
    input=$(sed -n 's/^# Input: //p' "$source")
    disk=$(sed -n 's/^# Disk: //p' "$source")
    # --disk only when the header names one (empty: both words vanish).
    output=$("$emulator" "$build/$name.elf" --input "$input" ${disk:+--disk} ${disk:+"$build/$disk"} 2> /dev/null)
    actual=$?
    # (A lesson without the line must print nothing: both are empty.)
    if [ "$actual" = "$expected" ] && [ "$output" = "$expected_output" ] && "$checker" "$build/$name.elf" --input "$input" ${disk:+--disk} ${disk:+"$build/$disk"} --check-undo > /dev/null 2>&1; then
        echo "PASS lesson $name"
    else
        echo "FAIL lesson $name (exit $actual, expected $expected; printed \"$output\", expected \"$expected_output\"; or undo check failed)"
        status=1
    fi
done
exit $status
