# tests

- `programs/lessons/`: short, heavily commented programs that each teach one idea, for stepping through in the debugger (Programs window, P). Each starts with a header:
  - line 1: the title, line 2: a one-line description (both shown in the Programs window);
  - `# Expect: exit N`: the exit code (`a0` at `ebreak`), checked by `run_lessons.sh` during `make test`, along with an undo check of the whole run;
  - `# Expect output: text` (optional): what the program prints through the UART, also checked;
  - `# Docs: a, b`: the Docs entries the lesson is about; the Docs window opens on the first.

  | Lessons | Topic |
  |---|---|
  | 01-06 | registers, add / sub, logic and shifts, big constants, loops, signed vs unsigned |
  | 07-10 | memory, function calls, recursion and the stack, 32-bit word operations |
  | 11-14 | CSRs, trap entry, mret, faults |
  | 15 | multiply and divide (M extension) |
  | 16-18 | an atomic counter, a spinlock, lr / sc (A extension) |
  | 19-20 | printing with the UART, setting it up like xv6 |
  | 21 | a timer interrupt from the CLINT |

- `programs/`: our own small bare-metal test programs (assembly, self-checking; see each `.s` file). Built and run by `make test` in `emulator/`. `link.ld` is the linker script for every program here. Most are assembled without compressed instructions; `rvc_check` (every compressed form) and `trap_check` are assembled with C (see the Makefile).
- `riscv-tests/`: the official RISC-V test suites: rv64ui (every RV64I instruction), rv64um (M), rv64ua (A), rv64uc (C, compressed instructions), rv64mi and rv64si (machine and supervisor mode). Two environments: "-p" (physical: no paging, machine mode) and "-v" (rv64ui / um / ua / uc again, in user mode under a small kernel that turns on Sv39 paging and maps pages on demand). `./fetch.sh` downloads them once, then `make riscv-tests` in `emulator/` builds and runs them; the -v tests need `brew install riscv64-elf-gcc`. Each test reports pass / fail through its `tohost` variable.
- `run_lessons.sh`: runs every lesson and checks its `# Expect` lines (part of `make test`).
- `compare_disasm.sh`: compares the emulator's disassembler with objdump for one program.
