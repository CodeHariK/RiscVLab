# TinyLab

A small computer and a small operating system for learning how an OS
works, without the weight of a real architecture. The little sibling of
RiscVLab's emulator and Xv6Odin: same ideas, much less to read.

- **The machine** runs RISC-V's 32-bit base instructions (RV32IM), so
  gcc builds programs for it, but everything around the instructions is
  made smaller: two modes, a few CSRs (RISC-V's names and instructions),
  a trap that saves every register by itself, two-level
  paging, and three simple devices. The spec: [docs/machine.md](docs/machine.md).
- **TinyOS** is a kernel in C in the spirit of xv6: processes, fork /
  exec / exit / wait, system calls, a page table per process, a file
  system, pipes, a shell. Without machine mode, a trampoline, spinlocks,
  the PLIC, virtio or the file system log.

Why it exists, and how each part compares with RISC-V and xv6:
[../docs/simplification.md](../docs/simplification.md).

## Layout

| Folder | What | Language |
|---|---|---|
| `docs/` | the machine spec (then the OS's design) | - |
| `machine/` | the machine: CPU, CSRs, traps, devices, ELF loading, the disassembler (no files, no terminal) | Odin |
| `cli/` | tinyemu, the command-line emulator (`--trace`, `--disasm`) | Odin |
| `debugger/` | tinydbg, the debugger window (RiscVLab's ui package: the same look) | Odin |
| `os/` | TinyOS, the kernel | C, two small assembly files |
| `user/` | user programs and their library | C |

The emulator is in Odin, like RiscVLab's: what a learner reads here
(the fetch loop, decoding, the bus, the devices) carries straight over to
the full RISC-V emulator next door, which is built the same way.

Debugging: `tinydbg`, a window to step through a program (T7, coming
in steps), and tinyemu's `--trace` (each instruction, its pc and what it
changed) and the report it prints when a program stops.

## Plan

Each step is small and has a `make check`.

| Step | What | Check |
|---|---|---|
| T1 | The machine spec, docs/machine.md | reviewed before any code |
| T2a (done) | The skeleton: RAM, a raw program image, the fetch / decode / execute loop, `addi`, `ebreak` stops and prints the registers | `li a0, 42` gives a0 = 42 |
| T2b (done) | The rest of the arithmetic, `lui`, `auipc` | known values in the register dump; a bad encoding stops |
| T2c (done) | Jumps and branches | every branch taken and not; a loop adds 1..10; a call returns; a misaligned jump stops |
| T2d (done) | Loads and stores, the bus, UART output | "hello"; every width, signed and unsigned; load and store faults stop |
| T2e (done) | Multiply and divide | mul / mulh* / div / rem, divide by zero, overflow |
| T2f (done) | ELF loading, `--trace` | the tests as ELF; a trace of registers and stores |
| T3a (done) | The six CSRs and the CSR instructions | read, write, set and clear bits; an unknown CSR is illegal |
| T3b (done) | The trap: the frame push, the jump to stvec (with stvec 0, a trap stops the machine) | a handler sees scause, stval, the saved registers |
| T3c (done) | `iret` | an `ecall` handler returns a result; every other register comes back; user-mode `iret` is illegal |
| T3d (done) | Kernel and user mode: `iret` into user mode, a trap back on the sscratch stack | a user-mode `ecall` arrives as scause 8, on the kernel stack; CSRs are illegal in user mode |
| T3e (done, from a code review) | A trap inside a handler (two frames, unwound newest first); iret ignores the saved pc's low 2 bits (as RISC-V's sepc); a frame that doesn't fit in RAM stops the machine without writing any of it; satp can't turn paging on before T5 | t3e_nested, t3e_iret_misaligned, t3e_frame_fault (`tinyemu --peek ADDRESS` shows the word there) |
| T4a (done) | The timer (time / stimecmp, RISC-V's), sie / sip, taking an interrupt | 5 timer interrupts; SIE holds one back in kernel mode, not in user mode; time is read-only |
| T4b (done) | `wfi`, with time jumping ahead while the CPU waits | 5 ticks 100000 apart in 93 steps; a wfi nothing can wake stops |
| T4c (done) | The device interrupt controller, UART input (`--input`) | typed text arrives by interrupt and is echoed in capitals |
| T5a (done) | Paging in kernel mode: satp's MODE on, the two-level Sv32 walk (4 KB pages, 4 MB megapages), R / W / X, page faults 12 / 13 / 15 with the virtual address in stval, a load across two pages, `sfence.vma` (no TLB: nothing to forget) | t5a_paging (a page at 0x40000000 reads back through RAM), t5a_faults (each fault); and one idea at a time, the page tables written as data at 0x80100000 so each runs a few instructions: t5a_megapage, t5a_page, t5a_fault_load, t5a_fault_store, t5a_fault_fetch, t5a_cross |
| T5b (done) | User pages: user mode may use only U pages; kernel mode never runs one, and reads / writes one only with sstatus.SUM; the Paging tab says which rule a walk broke | t5b_user (a user program at its own virtual address, a system call and back), t5b_user_fault (it loads from a kernel page: scause 13), t5b_sum_fault, t5b_sum (the kernel on a user page without and with SUM), t5b_kernel_fetch (the kernel jumps into a user page: scause 12) |
| T5c (done) | The CPU sets A (any access) and D (a store) in the leaf entry, once the whole access has worked; the trap frame is pushed and iret reads it through the page table, as the kernel; the trace shows the physical address of the pc and of each store | t5c_accessed, t5c_dirty (and its trace), t5c_cross_dirty (D in both pages; a store that faults marks nothing), t5c_frame_virtual (the kernel stack at a virtual address), t5c_frame_fault (no page for the frame: the machine stops), t5c_iret_fault (scause 13) |
| T5d1 (done) | The Paging tab (side panel): satp, and the walk for the next fetch and load / store: each level's table, entry and flags, then the physical address or the fault and why; below, everything the table maps (`info mem` style, neighbouring pages merged) | t5a_faults: an unmapped load, a load across two pages |
| T5d2 (done) | The debugger sees memory as the CPU does: with paging on, Memory, Stack, Encoding and the frame column read through the page table (any mapped page, nothing changed), Memory says where each page shown is in physical memory; Source and Disassembly find code that paging runs at another address (a user program) at its physical address; the header shows pc's physical address; a stack sp moves to (a user stack, a kernel stack at a virtual address) gets its own entry in the Stack tab | t5b_user in user mode (Source, Disassembly, Memory, Stack), t5c_frame_virtual in its handler (Stack, the frame column) |
| T6a (done) | The disk, polled: BLOCK / ADDR / COMMAND, 100 steps later the block is copied (ADDR is physical: no page table) and DONE set; ERROR for a block past the end, a buffer not in RAM, no disk; a command while BUSY is ignored; `tinyemu --disk FILE` (a copy: the file never changes); build/tests/disk.img made from tests/disk.txt | t6a_read, t6a_early (the buffer before DONE: the old bytes), t6a_write (write a block, read it back), t6a_error, t6a_busy, t6a_no_disk |
| T6b (done) | The disk's interrupt: its PENDING bit is on while DONE (ACK ends it); wfi jumps time to when a running command finishes; tinydbg `--disk FILE`, a test's `# args: --disk` image in the Programs window, and the disk in the Devices tab (its registers, what it is doing, when it finishes, why it failed) | t6b_interrupt (wfi, the handler sees PENDING = 2, ACKs), t6b_wfi_forever (the disk idle: nothing can come) |
| T7a (done) | The machine as a library (`machine/`), tinyemu in `cli/`; a disassembler (objdump's text, checked against it), `--disasm`, and the trace shows each instruction | 25 programs' code matches objdump |
| T7b (done) | The debugger window (`debugger/`: RiscVLab's ui package, raylib + Clay): registers and the mode, the disassembly around pc, Step, Reset | open a test program and step through it |
| T7d (done) | The CSRs and what each value means; the trap frame being handled, beside the registers; the Encoding panel (the instruction at pc, field by field) | step into a trap handler (t3c_iret) |
| T7h (done) | The Source tab beside Disassembly: the test's .s file, pc's line highlighted, the last step's marked (the build writes a .lines map: `as -g`, tests/elf_lines.sh) | step through t3c_iret in its source, the `.word` included |
| T7f (done) | Prev (the left arrow), by replay: load the program again, run the steps before the last one (no undo history) | `--steps 28 --back 4` looks exactly like `--steps 24`, across a trap and an iret |
| T7g (done) | The Programs window (P): every built test program with what it is about, search, Up / Down, Enter; the theme and the last program remembered (~/Library/Application Support/TinyLab/tinydbg.json) | open t4c_echo from the window; it reopens next time |
| T7e (done) | The Console: the UART's output and the input not read yet; click it to type (recorded with its step, so Prev replays it); a program waiting in wfi for input goes on when something is typed | t4c_echo: type, step on, go back across the typing |
| T7i (done) | Panels and tabs, as in RiscVLab's debugger: Source / Disassembly, Registers, the side panel (CSRs), Encoding and Console in a bottom row; each panel's tab saved | the same views, RiscVLab's layout |
| T7j (done) | The Memory tab (side panel): words or bytes (and characters) around the next load / store, the last store, the last load or store, sp or pc; a device register named instead | step through t2d_memory; t2d_hello's string |
| T7k (done) | The Devices tab (side panel): the interrupt controller's and the UART's registers, their values (worked out, so looking takes nothing) and what they mean; the next and the last register used coloured | t4c_echo: PENDING, then STATUS and DATA as the handler reads them |
| T7m (done) | Disassembly with the program's names (functions and labels from the ELF's symbol table, above their address and after a jump's target), and a Real / Shorthand switch (mv, li, ret, ...: `tinyemu --disasm --short`, checked against plain objdump); the mouse wheel scrolls the code panel | k0a_calls: `jal ra,80000008 <square>` |
| T7n (done) | The Path tab (bottom row, beside Encoding): the emulator functions the last step went through, as a tree, each with its file and line (machine/path.odin, RiscVLab's step path cut down; only the debugger records it) | an ecall: cpu_step, execute, exec_system, trap_cause, take_trap |
| T7l (maybe) | Dragging the dividers between panels, and panels onto each other to swap them (RiscVLab's panel_layout.odin) | |
| T7c (later) | Run and breakpoints (click a disassembly line) | run to a breakpoint |
| K0a (done) | C on the bare machine: gcc -O0 for RV32IM, tests/crt0.s calls main, C tests checked like the others (`// expect:`), shown in the Source tab | k0a_calls (25 from three calls), k0a_hello (prints a string and a number) |
| K0b (done) | The Stack tab (side panel): the words from the top of the stack down to sp, under each frame's function and caller (the calls followed as they happen), saved ra and s0 named, a trap frame slot by slot | k0a_calls: _start > main > sum_of_squares > square |
| K0c (done) | More C: recursion (fib), more than 8 arguments (the 9th and 10th on the stack), an array and a struct in a frame, the same fib at -O0 and -O1 (programs named `_o1` / `_o2` get that level) | k0c_fib, k0c_fib_o1, k0c_args, k0c_locals |
| K1 | TinyOS boots and prints | |
| K2 | The page allocator, paging on | |
| K3 | Traps and the timer | |
| K4 | Processes, the scheduler, `swtch`, sleep and wakeup | |
| K5 | User mode and system calls | |
| K6 | fork, exit, wait, kill | |
| K7 | The disk driver, buffer cache, file system, pipes | |
| K8 | exec, the shell, user programs, a test suite | ls, a pipe, the tests |

## Build and run

```
make                               # the emulator: build/tinyemu
make check                         # build tests/*.s, check each against its "# expect:" lines,
                                   # and compare the disassembler with objdump's
build/tinyemu build/tests/t2d_hello.elf [--trace] [--input TEXT] [--disk FILE] [--max-steps N]
build/tinyemu build/tests/t2d_hello.elf --disasm      # list its code
make debugger                      # the debugger: build/tinydbg
make debugui                       # build it and the test programs, and open it
build/tinydbg                      # the last program (or the first test); Programs (P) picks another
build/tinydbg build/tests/t3b_trap.elf [--input TEXT] [--disk FILE]  # Step / Prev (the arrows), Reset
```

tinyemu loads a 32-bit RISC-V ELF file. A program runs until a trap
with no handler (stvec 0), usually its `ebreak`; then tinyemu prints why
it stopped (the trap's name, scause, stval, the mode) and the registers.
`--trace` prints a line per instruction on stderr: its pc, its bits,
its text (as `riscv64-elf-objdump -d -M no-aliases` writes it), and the
register or memory it changed, or the trap it took. With paging on, the
pc and each store also show their physical address:
`00400008 (80001008) ... [00401ffc -> 80102ffc]=00001234`.

## Needs

The Odin compiler (Homebrew `odin`) for the emulator, and riscv64-elf
gcc and binutils (Homebrew `riscv64-elf-gcc`, which carries the rv32im
libraries) for TinyOS and the user programs.
