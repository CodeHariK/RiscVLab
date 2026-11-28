#!/bin/sh
# Runs every built riscv-test through the emulator and prints a summary.
#
#   run.sh <rvemu> [build dir]
#
# A test passes when the emulator exits with code 0 (the test wrote
# "exit 0" to tohost). Exit status: 0 if every test passed.

emulator=$1
build=${2:-$(dirname "$0")/build}

# Tests that are built but not run yet, each with the reason. Remove a
# line when the emulator gets what the test needs.
skip_reason() {
    case "$1" in
    rv64mi-p-breakpoint) echo "debug triggers (tselect, tdata1): not implemented, nothing else needs them" ;;
    rv64mi-p-illegal)    echo "needs mstatus.TSR and satp (step 10b)" ;;
    rv64mi-p-pmpaddr)    echo "needs the PMP CSRs (step 10c)" ;;
    esac
}

passed=0
failed=0
skipped=""
failures=""
for test in "$build"/rv64??-p-*; do
    case "$(basename "$test")" in *.*) continue ;; esac  # skip .dis / .lines files
    name=$(basename "$test")
    reason=$(skip_reason "$name")
    if [ -n "$reason" ]; then
        skipped="$skipped\n  $name: $reason"
        continue
    fi
    if output=$("$emulator" "$test" --max-steps 1000000 2>&1); then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        failures="$failures\n  $name: $output"
    fi
done

echo "riscv-tests: $passed passed, $failed failed"
if [ -n "$skipped" ]; then
    printf "skipped:%b\n" "$skipped"
fi
if [ $failed -ne 0 ]; then
    printf "%b\n" "$failures"
    exit 1
fi
