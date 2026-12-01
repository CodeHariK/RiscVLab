#!/bin/sh
# Runs xv6's own test suite, usertests, on the emulator: fork, exec,
# pipes, the file system, running out of memory and disk, bad pointers
# and deliberate faults (the "usertrap(): unexpected scause" lines are
# tests faulting on purpose; xv6 kills that process and the test says
# OK). It checks the emulator as hard as anything here.
#
#   usertests.sh <rvemu>          the quick set (usertests -q): about 5 minutes
#   usertests.sh <rvemu> full     every test, the slow ones too: much longer
#
# The run ends when usertests prints "ALL TESTS PASSED" or "SOME TESTS
# FAILED" (rvemu --until). The output goes to build/usertests.log as it
# runs. Exit status: 0 if all passed.

emulator=$1
cd "$(dirname "$0")"
if [ ! -f src/kernel/kernel ] || [ ! -f src/fs.img ]; then
    echo "xv6 isn't built: run tests/xv6/fetch.sh, then tests/xv6/build.sh" >&2
    exit 1
fi
command="usertests -q"
if [ "$2" = "full" ]; then
    command="usertests"
fi
mkdir -p build
log=build/usertests.log
echo "running \"$command\" on xv6 (output in tests/xv6/$log)..."
"$emulator" src/kernel/kernel --disk src/fs.img --input "$command
" --until "ALL TESTS PASSED" --until "SOME TESTS FAILED" > "$log" 2>&1

tests=$(grep -c '^test ' "$log")
if grep -q "ALL TESTS PASSED" "$log"; then
    echo "PASS xv6 usertests: $tests tests, ALL TESTS PASSED"
    exit 0
fi
echo "FAIL xv6 usertests ($tests tests started); the end of the output:"
tail -20 "$log"
exit 1
