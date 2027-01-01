# TODO

The road from the emulator to xv6, then games and a C compiler. Small,
reviewable steps; each one gets tests, docs (docs/reference, Docs window)
and, where it teaches something new, a lesson.

## Done

- [x] RV64I base, Zicsr, Zifencei, machine-mode traps, mret
- [x] M extension: multiply and divide (lesson 15, rv64um tests)
- [x] A extension: lr / sc and the AMOs (lessons 16-18, rv64ua tests)
- [x] ELF and raw binary loading, tohost, riscv-tests (rv64ui, rv64um, rv64ua: 86 pass)
- [x] riscv-tests under paging: the 86 again as -v (user mode, Sv39, pages mapped on
      demand); with rv64uc (compressed, -p and -v) 197 pass in all
- [x] Undo history (step back), disassembler matching objdump
- [x] Debugger: source / disassembly / steps (compact and detailed), encoding,
      registers, CSRs, memory, stack, ELF tabs; Programs and Docs windows with
      search; lessons 01-21
- [x] Lessons name their Docs entries (# Docs: line); the Docs window opens on them
- [x] Reference docs: instructions, pseudo-instructions, directives, CSRs,
      traps, concurrency, ELF and memory map, devices, terms

## Emulator: on the way to xv6

- [x] UART at 0x10000000: programs can print (lessons 19, 20); Console tab in the
      debugger; devices on the bus with their own undo (receiving keys comes
      with xv6's console)
- [x] CLINT timer and machine-mode interrupts: msip, mtimecmp, mtime following
      the step clock (deterministic, undoable), interrupts taken at instruction
      boundaries, vectored mtvec, wfi as a nop (lesson 21)
- [x] User mode: mret down, ecall up, CSR levels enforced (lesson 24)
- [x] Supervisor mode: s-CSRs (sstatus, stvec, sepc, scause, stval,
      sscratch), medeleg, sret; mideleg, sie / sip, taking supervisor
      interrupts; the time CSR; mcounteren / scounteren
- [x] Sstc for xv6's timer: menvcfg.STCE, stimecmp, STIP from
      time >= stimecmp
- [x] Lessons in supervisor mode (25 delegation, 26 a supervisor
      interrupt, 27 the supervisor timer)
- [x] rv64mi / rv64si tests (UXL / SXL, TSR, satp in Bare mode, the PMP
      CSRs without checks; breakpoint skipped: debug triggers; dirty and
      icache-alias run with paging)
- [x] Time: wfi jumps the clock to the next alarm; rvemu --console waits
      out the skipped time in real time (no host clock needed)
- [ ] UART output is kept whole (undo puts back its length); a long xv6
      session will want the oldest output dropped (rvemu has printed it)
- [x] Sv39 paging: the walk for every fetch, load, store and atomic below
      machine mode (and machine mode with MPRV), page faults, A / D set by
      the hart, satp, sfence.vma; the debugger follows a virtual pc, a
      Paging tab shows each walk, the Steps tab explains faults and A / D;
      lesson 28; a TLB (64 entries each for fetches, loads, stores)
- [x] C extension (compressed 2-byte instructions), so stock xv6 builds
      (rv64gc minus F and D) run unchanged: the hart expands them; the
      disassembler, --trace and the debugger (listing, step details, the
      Encoding tab's 16-bit fields) know them; rv64uc passes; lesson 29
- [x] PLIC (interrupt controller) and UART interrupts: lesson 30; input from
      rvemu --input, lessons' "# Input:" line, rvemu --console and typing
      into the debugger's Console
- [x] virtio disk (xv6's file system): the registers, requests on queue
      notify with undo, the Devices tab; rvemu --disk and lessons' "# Disk:"
      line; lesson 31. Later: trim the device's undo log with the history
- [x] Boot stock xv6 with one hart (CPUS=1): tests/xv6/fetch.sh and
      build.sh build it unmodified (done); it reaches the "$ " prompt in
      under 600M steps; speed with paging on (a TLB, wfi jumping to the
      next alarm, a table of compressed expansions); typed input arrives
      once the driver listens; make xv6 runs ls and echo in its shell
      and checks the output; rvemu --console, xv6's shell in a terminal,
      idle time waited out in real time; in the debugger: rvdbg --disk,
      Run to a breakpoint (--run-to), xv6's C source in the Source and
      Steps tabs, typing into the Console; usertests passes, quick (69
      tests) and full (75), make usertests, rvemu --until (done)
- [ ] More harts (xv6's default: CPUS=3), later. The plan:
      H1 harts[] in the machine (own registers, CSRs, TLB, mhartid), one
         instruction per hart per round, one machine clock;
         machine.cpu -> machine.harts[0]
      H2 the CLINT per hart (msip[n], mtimecmp[n]); interrupt lines per hart
      H3 PLIC contexts per hart (2n machine, 2n + 1 supervisor)
      H4 LR / SC across harts: another hart's store breaks a reservation
      H5 wfi: a hart sleeps until an interrupt is pending for it; the clock
         jumps only when all sleep; undo records which hart ran
      H6 rvemu --harts N; xv6 built with CPUS=3; make xv6 / usertests on 3
      H7 the debugger: choose the hart shown; Steps say which hart ran
      H8 lesson 32: two harts, a spinlock with amoswap; a harts docs entry

## xv6 in Odin

- [x] Odin freestanding kernel on this emulator (O1): Xv6Odin/Makefile,
      Odin -> LLVM IR -> llc (medany) -> ld; no floating point; boots,
      make check; the Source view shows the Odin code (no QEMU: the
      emulator, which passes usertests, is the reference)
- [x] Port xv6 piece by piece (Xv6Odin): O2 start (machine mode, into
      supervisor mode; done), O3 console and printk (done), O4 kalloc and paging (done),
      O5 traps, timer, PLIC (done), O6 processes and user mode (done), O7 the file system and
      the virtio disk (done: stock init and sh run), O8 stock xv6's user programs and
      usertests (done: quick 69 and full 75 pass)

## TinyLab

A simple machine (RV32IM instructions, two modes, memory-mapped control
registers, a CPU-saved trap frame, two-level paging, three simple
devices) and TinyOS, a small xv6-like kernel in C, for beginners. Plan
and steps: [TinyLab/README.md](TinyLab/README.md).

- [x] T1 the machine spec (TinyLab/docs/machine.md)
- [x] T2 the emulator's CPU: RV32IM, the bus, UART output, ELF loading, --trace
- [ ] T3..T6 the rest of the machine: traps (T3 done), interrupts and the timer (T4 done), paging (T5a done, T5b..T5d), the disk
- [ ] T7 a debugger UI (moved before T5 / T6; T7a, the machine as a library
      and a disassembler checked against objdump, T7b, the window with the
      registers, disassembly and Step, T7d, the CSRs, the trap frame and the
      Encoding panel, T7e, the Console with typing, T7f, Prev by replay
      from the start, T7g, the Programs window and saved settings, T7h,
      the Source tab, T7i, RiscVLab's panels and tabs: done; T7j Memory,
      T7k Devices: done; T7l dragging panels maybe;
      T7c, Run
      and breakpoints: later): a cut-down copy of
      RiscVLab's (registers, disassembly with breakpoints, memory, CSRs and
      the trap frame, console, C source); Prev by replay from a snapshot
      (as in "Maybe later" below), no undo log; no Docs window
- [x] K0 C on the bare machine, to learn the call stack before the OS
      (K0a, crt0 and the first C tests, K0b the Stack tab, K0c more C: done)
- [ ] K1..K8 TinyOS

## Graphics and games

- [ ] Framebuffer device: pixels in memory, shown in a window / Display tab
- [ ] Input device: keys and mouse as registers, interrupts through the PLIC
- [ ] xv6 driver and device file for the framebuffer and input
- [ ] Simple games (Pong, Snake, Tetris)
- [ ] Command-queue "GPU": fill, copy sprite, draw triangle; DMA and
      completion interrupts
- [ ] Tiny GUI library and window manager on xv6

## C compiler from scratch

- [ ] Lexer, recursive-descent parser, AST
- [ ] Stack-machine code generator emitting RISC-V assembly
- [ ] Locals, functions (calling convention), pointers, arrays, structs,
      globals, strings
- [ ] Compile the lessons' C equivalents, then xv6 user programs or the games

## Own ISA: simple, but runs an OS

After xv6 on RISC-V: by then it is clear which parts an OS really needs,
and xv6's tests have shown the emulator is right. A "RISC-V distilled"
that the C compiler targets, the games run on, and that fits an FPGA.
Most of RISC-V's weight is the privileged side's generality (three modes,
delegation, extensions), not the instructions.

- [ ] Look at small designs for ideas: Wirth's RISC5 (Project Oberon),
      MIPS R3000 with OS/161 (software-filled TLB), Nand2Tetris Hack
- [ ] Design it: 32-bit, 16 registers, about 40 instructions; two modes
      (user, kernel), one trap vector, a few control registers (status,
      cause, epc, trap value, page-table base); one timer compare; a
      two-level page table; one interrupt line from a simple controller
- [ ] Spec document and encoding tables, written like docs/reference
- [ ] Emulator core for it, reusing the bus, devices, undo history,
      debugger and docs system
- [ ] Assembler, then a C compiler back end for it
- [ ] Port the small OS (xv6 in Odin, or a smaller one) to it
- [ ] Maybe: run it on an FPGA

## Maybe later

- [ ] After TinyOS: a website teaching RISC-V (RV32) and TinyOS, in the
      style of Crafting Interpreters (craftinginterpreters.com): one
      chapter per plan step (T2 the CPU ... T5 paging, K0 C and the
      stack, K1..K8 TinyOS), each ending in something that runs. Material
      already here: the test programs as the chapters' examples (their
      header comments and expect lines), docs/machine.md as the reference
      appendix, tinydbg --steps N --tab ... --screenshot for figures
      regenerated from the real code, and the questions asked along the
      way as asides.
      Started in TinyLab/docs/book (Chapters 0 to 6, and a timeline).
  - [ ] The book's code is C (decided at Chapter 4, after seeing it in
        both), as TinyOS will be: docs/book/code/<chapter>/main.c, grown
        a chapter at a time. After TinyOS, make the book's machine and
        TinyLab/machine (Odin) one: the C one, checked by the same tests
        and by comparing traces. The debugger stays in Odin: readers only
        use it, and Odin can call C, so it could run on the C machine.
  - [ ] A chapter "Calling a function", after the reader knows RISC-V's
        basic instructions and before C on the bare machine (K0):
        - the return address: a call puts it in ra, and a second call
          overwrites it, so it has to be saved somewhere
        - why a stack is the right data structure: the last function
          called is the first to finish, so what was saved last is
          needed first; saving and dropping a frame is one addition to
          sp; no searching, no gaps; and every call gets its own frame,
          so a function can call itself. Compare what goes wrong with a
          fixed box per function (no recursion) and with a queue
        - parameters: a0..a7, the ninth on on the stack; the result in a0
        - what each of the 32 registers is for, and who saves it (a map
          to click); only an agreement: the hardware knows x0, and on
          our machine sp, where a trap pushes its frame
        - history: EDSAC's functions wrote their own jump back (1949),
          Turing's "bury" and "unbury" (1946), Burroughs B5000 (1961)
        - figures from the real programs: k0a_calls, k0c_fib, k0c_args
  - [ ] History for other chapters, from the first draft (git: bb78492,
        docs/book/00_risc_and_cisc.html): traps: the 6502 pushes 3 bytes
        on an interrupt and RTI pops them, as our frame and iret; paging:
        the Atlas (1962); a CISC aside: microcode.
  - [ ] Check the book's dates and history against sources.
  - [ ] A page near the start, "What we build, and what we leave out".
        What a simple OS can't do without: instructions and memory, two
        modes, traps (system calls), a timer interrupt, memory
        protection (paging), a console and a disk. What we leave out:
        for speed only (pipelining, prediction, superscalar and out of
        order, caches, the TLB); instructions (atomics, floating point,
        vectors, compressed, 64-bit); system (more cores, machine mode
        and PMP, firmware, the PLIC, virtio, network, graphics). And the
        one thing ours does more of: a trap saves all the registers.
  - [ ] The next three chapters are optional reading, "How real chips go
        faster", after TinyOS, marked "you can skip this": figures, and
        nothing to build. Start from why software needn't know: a
        pipelined CPU must give the same results (data, control and
        structural hazards), while several cores are visible to the OS.
  - [ ] A chapter on pipelining: starting the next instruction before the
        last one is finished (fetch, decode, execute overlapped), and
        what gets in the way: an instruction that needs the result of
        the one before, a branch (stalls, forwarding, prediction). Shows
        what RISC's fixed-size, simple instructions are good for. Our
        machine runs one instruction at a time, so this is a figure to
        step through, not a change to it.
  - [ ] A chapter on parallelism, the ways to do more at once: several
        instructions per step (superscalar), one instruction on many
        numbers (SIMD, vectors), and several cores (the next section).
        In that order: pipelining, parallelism, then cores.
  - [ ] A section on one core and many: why CPUs got faster by raising
        the clock until the mid 2000s, the power wall that ended it, and
        why chips got more cores instead; then what a second core would
        change in TinyOS (turning interrupts off is no longer enough:
        atomic instructions, spinlocks). Goes after the locks and
        scheduler chapters (K4), where TinyOS counts on one CPU.
- [ ] After TinyOS: build the chip, perhaps as a second book. Four steps,
      each checked against the one before:
      1. A pipeline model in the emulator: five stages, bubbles,
         forwarding, a branch guess, and a count of clock ticks. The
         results must stay the same; only the ticks differ.
      2. The CPU in Verilog, no pipeline, one instruction at a time.
         Simulated on the Mac (Verilator), its trace compared with the
         emulator's on the test programs.
      3. The pipeline in Verilog: comparators and forwarding, stalls,
         cancelling after a wrong guess.
      4. On an FPGA, running TinyOS.
      Harder in hardware than in the emulator: a trap's frame (33 words
      written one after another) and the page table walk each need a
      small controller; memory takes more than one tick, so the CPU has
      to wait for it.
- [ ] Debugger: step back by replay instead of an undo log. People step a
      few hundred instructions by hand, so: when stepping starts (the
      program opens, or a Run stops) save one snapshot (registers, pc,
      devices, RAM); Prev restores it and replays the k - 1 steps since.
      Removes core/history.odin, the per-step undo record and its hooks
      (reg_write, stores, CSRs, device undo, clock_jump, the TLB flush),
      --check-undo and the second build (rvemu-check). Devices only need
      save / restore. Console input typed in the debugger is recorded with
      its step so a replay sees it at the same moment. Prev before the
      snapshot: replay from reset (slow, rare) or not offered.
- [ ] Pre-decoded instruction cache (2-3x faster interpreter)
- [ ] WebAssembly build of the debugger
- [ ] Bitmap or own TrueType font rendering
