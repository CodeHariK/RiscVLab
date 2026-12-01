#!/bin/sh
# Boots stock xv6 (fetch.sh, build.sh) on the emulator, types two
# commands into its shell, and checks what comes out:
#
#   xv6 kernel is booting          the kernel started (main)
#   init: starting sh              init ran from the disk, and started the shell
#   README ... usertests           ls listed the file system
#   $ hello from rvemu             echo ran, and the shell prompted again
#   $ typed live                   the same through --console, from a pipe
#
#   run.sh <rvemu>
#
# The commands are given with --input: they arrive once xv6's uartinit
# turns on the UART's receive interrupt (docs: uart), and the console
# echoes them at once, so they show up before init's line, as typing
# ahead does. xv6 never exits, so the run stops at a step limit: the
# shell is done by about 450M steps (4 seconds); 600M leaves room.
# Exit status: 0 if everything was there.

emulator=$1
cd "$(dirname "$0")"
if [ ! -f src/kernel/kernel ] || [ ! -f src/fs.img ]; then
    echo "xv6 isn't built: run tests/xv6/fetch.sh, then tests/xv6/build.sh" >&2
    exit 1
fi

output=$("$emulator" src/kernel/kernel --disk src/fs.img --max-steps 600000000 --input "ls
echo hello from rvemu
" 2>&1)

status=0
check() {
    if printf '%s\n' "$output" | grep -q "$1"; then
        echo "PASS xv6: $2"
    else
        echo "FAIL xv6: $2 (no \"$1\" in the output)"
        status=1
    fi
}
check '^xv6 kernel is booting$' "the kernel booted"
check '^init: starting sh$' "init started the shell"
check '^README ' "ls listed README"
check '^usertests ' "ls listed usertests"
check '^\$ hello from rvemu$' "echo ran and the shell prompted again"

# The live console (--console), fed from a pipe: the bytes are typed in
# as they come, and with no keyboard nothing is waited out in real time.
output=$(printf 'echo typed live\n' | "$emulator" src/kernel/kernel --disk src/fs.img --console --max-steps 600000000 2>&1)
check '^\$ typed live$' "a command typed through --console ran"
if [ $status -ne 0 ]; then
    echo "--- the output was:"
    printf '%s\n' "$output"
fi
exit $status
