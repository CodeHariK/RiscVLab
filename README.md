# RiscVLab

A learning project: a RISC-V emulator and an xv6 port, both written in [Odin](https://odin-lang.org).

| Folder | What it is | Runs on |
|---|---|---|
| `emulator/` | RISC-V emulator modelled on QEMU's `virt` board | macOS (host) |
| `Xv6Odin/` | Port of MIT's xv6-riscv kernel and user programs | riscv64, freestanding |
| `TinyLab/` | A small 32-bit machine (RV32IM instructions, a simple machine around them) and TinyOS, a small xv6-like kernel in C, for beginners | macOS (host) / the TinyLab machine |
| `tests/` | Lessons, our own test programs, the official `riscv-tests` runner | host |
| `docs/` | How the emulator is built, and reference pages (also in the debugger's Docs window) | - |

## Emulator target

- RV64IMA + Zicsr + Zifencei (C extension optional, later)
- M / S / U privilege modes, traps, interrupts, delegation
- Sv39 virtual memory
- Devices: CLINT (timer), PLIC, 16550 UART, virtio-mmio block disk

## Milestones

1. **Emulator core:** a simple step-by-step interpreter. *Done: RV64IMA, Zicsr, Zifencei, machine-mode traps and interrupts, ELF loading, undo (step back), the UART and the CLINT timer, a step debugger with 21 lessons and reference docs.*
2. **Conformance:** pass `riscv-tests` (unprivileged + privileged). *rv64ui, rv64um, rv64ua, rv64uc, rv64mi, rv64si: 197 pass, physical (-p) and under paging (-v); only rv64mi-p-breakpoint (debug triggers) is skipped.*
3. **Boot stock xv6-riscv (C)** on RiscVOdin, reaching a shell prompt. *Done: unmodified xv6 (tests/xv6/fetch.sh, build.sh) boots to its shell and runs commands; `make xv6` boots it, runs `ls` and `echo`, and checks the output (about 10 seconds). To use its shell: `emulator/build/rvemu tests/xv6/src/kernel/kernel --disk tests/xv6/src/fs.img --console` (Ctrl-A x quits). xv6's own test suite passes: `make usertests` (the quick set, 69 tests, about 5 minutes; `FULL=1`, all 75, about 14). The debugger opens it too, runs to a breakpoint, and shows its C source (see emulator/README.md).*
4. **Odin freestanding test:** *Done: an Odin kernel built freestanding (Odin -> LLVM IR -> llc with the medany code model -> ld) boots on the emulator and prints over the UART; see [Xv6Odin/README.md](Xv6Odin/README.md).*
5. **Port xv6 to Odin, one subsystem at a time:** console/UART -> traps -> allocator -> virtual memory -> processes/scheduler -> syscalls -> file system -> virtio disk.
   Each step runs on the emulator, with stock xv6 (which passes its usertests there) as the reference for what the piece should do.

## References

- [RISC-V Unprivileged ISA (PDF)](https://docs.riscv.org/reference/isa/_attachments/riscv-unprivileged.pdf): RV64I, M, A, Zicsr
- [RISC-V Privileged ISA (PDF)](https://docs.riscv.org/reference/isa/_attachments/riscv-privileged.pdf): machine/supervisor mode, CSRs, traps, Sv39
- [xv6 RISC-V book (online)](https://mit-pdos.github.io/xv6-riscv-book/): traps, page tables, processes, as xv6 uses them
- [xv6-riscv source](https://github.com/mit-pdos/xv6-riscv)
- [riscv-tests](https://github.com/riscv-software-src/riscv-tests)
- [Spike](https://github.com/riscv-software-src/riscv-isa-sim): reference simulator for trace diffing
