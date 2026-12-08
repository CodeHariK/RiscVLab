# Simplifying the emulator and xv6

What is in the RISC-V emulator (RiscVOdin) and in xv6 (stock C and
Xv6Odin) today, file by file, and how each part could be simpler for a
beginner while keeping what a beginner should learn. Written 2026-12-04,
after Xv6Odin passed xv6's usertests (O8).

Line counts leave out blank lines and comment-only lines for xv6; for the
emulator they are whole files (its files are heavily commented). Sizes
"after" are estimates for the simplified design, not measurements.

## Summary

Both systems are larger than a beginner needs. Most of the weight is in
RISC-V's privileged architecture and in devices copied from QEMU's `virt`
board, not in the instructions and not in the OS ideas.

- The emulator: about 7,900 lines of core, devices, loader, disassembler
  and CLI, plus 10,100 lines of debugger and 5,200 of unit tests. Of the
  core's 4,550 lines, the instructions take about 1,300; CSRs, privilege
  modes, traps, interrupts, Sv39 paging and the TLB take about 2,000.
- xv6: about 4,650 lines of stock C kernel and 3,900 of Xv6Odin. The hard
  parts for a beginner are the five assembly files, the trap path (the
  trampoline and the page-table switch), Sv39, the PLIC and virtio, and
  spinlocks for several harts.

The simplifications, both sides together:

1. Two privilege modes (kernel, user) instead of three, with no
   delegation and no machine-mode setup code (`start.c`, `mret`).
2. The CPU saves all registers on a trap and `iret` restores them. This
   removes `kernelvec.S`, `trampoline.S` and their 31-register save lists.
3. Two-level paging, with the kernel mapped in every address space. This
   removes Sv39's third level, the trampoline page, the page-table switch
   on every trap, and most of copyin / copyout.
4. Simple devices: one pending / enable interrupt register and a timer
   instead of the PLIC and the CLINT; a simple block disk instead of
   virtio queues.
5. One hart, so the OS needs no spinlocks and the CPU no atomics.
6. RV64IM only: no compressed (C) or atomic (A) instructions.

Kept: the RISC-V instructions themselves (so Odin, gcc and binutils still
build the kernel and the user programs), and every OS idea: processes,
fork / exec / wait, system calls, paging, the file system, pipes, the
shell.

| Part | Today | After (estimate) |
|---|---|---|
| Emulator core + devices | 6,190 lines | about 3,300 |
| Emulator debugger | 10,100 lines | about 9,000 (fewer tabs and decodes) |
| xv6 kernel (Odin) | 3,900 lines + 251 lines of assembly | about 2,300 + 30 lines of assembly |

## Part 1: The emulator

### At a glance

| Folder | Files | Lines | What it is |
|---|---|---|---|
| core/ | 28 | 4,551 | the CPU, instructions, CSRs, traps, interrupts, paging, the bus, undo history |
| devices/ | 5 | 1,636 | CLINT, PLIC, UART, virtio disk |
| loader/ | 3 | 457 | ELF and raw images into RAM |
| disasm/ | 4 | 533 | the disassembler (also compressed instructions) |
| cli/ | 9 | 708 | `rvemu`: options, trace, the live console, the undo self-check |
| debugger/ | 62 | 10,114 | `rvdbg`: state, UI, 34 view files (tabs, explanations, docs window) |
| unit_tests/ | 22 | 5,191 | unit tests |
| docs/reference/ | 14 | | the reference the Docs window shows |
| tests/ | | | 32 lessons, test programs, riscv-tests, xv6 scripts |

The core in groups:

| Group | Lines | Files |
|---|---|---|
| Instructions | 1,316 | decode, execute, rv64i_alu, rv64i_alu_word, rv64i_control, rv64i_load_store, rv64i_system, rv64i_upper, rv64m, rv64a, rv64c |
| CPU, machine, undo | 948 | cpu, step_path, machine, history, zeroed_pages(_wasm) |
| Privileged: CSRs, modes, traps, interrupts | 1,476 | csr, zicsr, privilege, trap, trap_entry, trap_return, interrupts |
| Paging | 506 | paging, tlb |
| Bus, memory map | 305 | bus, memory_map |

### The CPU core and instructions

| File | Lines | What it does | Simplify |
|---|---|---|---|
| cpu.odin | 225 | the hart's state (registers, pc, mode), `cpu_step`: fetch, the compressed fast path, execute | keep; drop the compressed fast path and 2-byte fetch |
| decode.odin | 78 | field extractors for the six 32-bit formats | keep |
| execute.odin | 62 | dispatch by major opcode | keep |
| rv64i_alu.odin | 103 | OP / OP-IMM on 64-bit registers | keep |
| rv64i_alu_word.odin | 70 | the RV64 `W` instructions (32-bit math, sign-extended) | keep: compilers emit them for C `int` |
| rv64i_control.odin | 83 | JAL, JALR, branches; 2-byte target alignment | keep; alignment becomes 4 bytes |
| rv64i_load_store.odin | 76 | loads and stores through paging | keep |
| rv64i_upper.odin | 22 | LUI, AUIPC | keep |
| rv64i_system.odin | 81 | FENCE, ECALL, EBREAK, WFI (and the wfi clock jump) | keep, renamed for the new trap and `iret` |
| rv64m.odin | 154 | multiply and divide | keep |
| rv64a.odin | 235 | LR / SC and the AMOs | drop: one hart, nothing to be atomic against |
| rv64c.odin | 352 | the compressed instructions, 2 bytes each, and their 64K-entry table | drop: every instruction 4 bytes, no expansion step |
| step_path.odin | 150 | which emulator functions a step went through, for the debugger | keep |

Instructions after: about 750 lines (from 1,316).

### The privileged side

This is where RISC-V is most general and a beginner gets lost.

| File | Lines | What it does | Simplify |
|---|---|---|---|
| csr.odin | 756 | 37 CSRs (and 16 PMP address registers): machine and supervisor status, trap vectors, causes, delegation (medeleg, mideleg), PMP, menvcfg, counteren, Sstc's stimecmp, counters, ids; read / write rules and masks | about 6 control registers: status (mode, previous mode, interrupts on, previous), cause, epc, tval, page-table base, kernel stack. About 120 lines |
| zicsr.odin | 99 | the six CSR instructions | either keep `csrr` / `csrw` over the 6-register table, or make the registers memory-mapped and drop the instructions (see the open decisions) |
| privilege.odin | 77 | three modes; mstatus's MPP and SPP | two modes, one previous-mode bit |
| trap.odin | 77 | cause numbers (exceptions, interrupts with bit 63) | keep, shorter list |
| trap_entry.odin | 167 | which mode takes a trap (delegation), what the hart saves (mepc / sepc, mcause / scause, mtval / stval, MPP / SPP, MPIE / SPIE) | one rule: switch to the kernel stack if from user, push all 31 registers + pc + status on it, kernel mode, interrupts off, jump to the one vector. About 60 lines |
| trap_return.odin | 103 | MRET and SRET | one `iret`: pop the frame, back to the saved mode. About 30 lines |
| interrupts.odin | 197 | mip / mie / sip / sie bits per mode, which device drives which bit, priority between modes | one pending register and one enable register, one bit per device; an interrupt is taken when pending & enabled and interrupts are on. About 60 lines |
| paging.odin | 432 | Sv39: three levels, superpages, A and D bits (ADUE), SUM and MXR, page faults per access type, SFENCE.VMA | two levels over a 32-bit virtual space (10 + 10 + 12 bits), 4 KB pages only, PTE flags V R W X U, no A / D, no SUM / MXR. About 200 lines |
| tlb.odin | 74 | three 64-entry tables tagged by page and mode, flushed on SFENCE.VMA and satp writes | keep (it halves the time with an OS running); the tag loses the mode bits |

Privileged side after: about 550 lines (from about 2,000).

### The machine and devices

| File | Lines | What it does | Simplify |
|---|---|---|---|
| bus.odin | 269 | routes a physical address to RAM or a device | keep |
| memory_map.odin | 36 | QEMU `virt`'s addresses: CLINT 0x2000000, PLIC 0xc000000, UART 0x10000000, virtio 0x10001000, RAM 0x80000000 | a new, shorter map: control registers, interrupt controller + timer, UART, disk, RAM |
| machine.odin | 364 | the whole computer: hart, bus, devices, history; the front ends' API | keep |
| history.odin | 162 | undo: what each step changed, so Prev can put it back | keep (it is the debugger's best teaching tool) |
| clint.odin | 230 | mtime, mtimecmp, msip per hart | merge into the interrupt controller as one timer: a counter and a compare register. About 50 lines |
| plic.odin | 337 | 1,024 sources, priorities, per-context enables and thresholds, claim / complete | replaced by the pending / enable registers above. About 60 lines |
| uart.odin | 359 | an NS16550A: FIFOs, line control, baud latch, interrupt status, the "listening" flag for typed input | keep the chip programs know, but only data, status and interrupt enable. About 180 lines |
| virtio.odin | 366 | the MMIO register set, feature negotiation, queue setup | replaced by a block disk with 5 registers: block number, memory address, command (read / write), status, interrupt ack. About 120 lines for both files |
| virtio_queue.odin | 344 | descriptor chains, available and used rings, DMA | (see above) |

Devices after: about 410 lines (from 1,636).

### Tools around the core

| Part | Lines | What it does | Simplify |
|---|---|---|---|
| loader/ | 457 | ELF64 and raw images | keep |
| disasm/ | 533 | instruction text, register and CSR names, compressed instructions | drop compressed (106) and most CSR names |
| cli/ | 708 | options, trace, `--console`, `--until`, undo self-check | keep |
| debugger/ | 10,114 | 34 view files: registers, steps, path, encoding, disassembly, memory, stack, paging, CSRs, devices (with a virtio tab), console, source, ELF, docs | keep; the CSR tab, its explanations (csr_meaning), the paging tab, the virtio tab and compressed_encoding get smaller; a trap-frame view is added |
| unit_tests/ | 5,191 | per-file tests | tests for dropped parts go; new ones for the trap push / `iret`, two-level paging and the new devices |
| docs/reference | 14 files | csrs, traps, paging, devices, encodings, ... | csrs, traps, paging and devices are rewritten, much shorter |
| tests/ | | 32 lessons, riscv-tests, xv6 scripts | riscv-tests check the full RISC-V privileged spec, so they no longer apply to the new machine; lessons about M-mode and CSRs are rewritten |

## Part 2: xv6

### At a glance

| | Stock C | Xv6Odin |
|---|---|---|
| Kernel files | 40 (.c and .h) + 4 .S + kernel.ld | 27 .odin + 5 .S + kernel.ld |
| Code lines (no comments, no blank lines) | 4,474 + 172 assembly | 3,675 + 251 assembly |
| usertests -q / full | about 5 / 14 minutes | about 7 / 21 minutes (`-o:minimal`); `-o:speed` matches C |
| User programs | 20 (init, sh, ls, cat, wc, grep, usertests, ...) | the same, from stock xv6's fs.img |

Odin needs no `defs.h` (143 lines of declarations) or `string.c` (88), and
its headers live in their files (`proc.h` in `proc.odin`).

### Boot, machine setup and assembly

| File (C / Odin) | Lines C / Odin | What it does | Simplify |
|---|---|---|---|
| entry.S | 12 / 17 | every hart starts here: give it a stack, call `start` | gone: the CPU starts in kernel mode with sp at the top of RAM, so the kernel starts in Odin |
| start.c / start.odin | 35 / 24 | machine mode: delegate traps to S-mode, PMP, the Sstc timer, tp = hart id, `mret` into `main` | gone: no machine mode |
| main.c / main.odin | 39 / 42 | the setup order; other harts wait for hart 0 | keep, shorter (one hart) |
| riscv.h / riscv.odin + riscv.S | 308 / 88 + 73 | CSR accessors (inline asm in C, one assembly function each in Odin), PTE and satp helpers | about 20 lines: the 6 control registers (memory-mapped: plain loads and stores) and the PTE helpers |
| kernelvec.S | 42 / 42 | a trap in the kernel: save 31 registers on the stack, call kerneltrap, restore, sret | gone: the CPU pushes the frame |
| trampoline.S | 87 / 88 | a trap from user mode: save 31 registers to the trapframe, switch satp, call usertrap; userret does the reverse | gone: the CPU pushes the frame on the kernel stack, and no page-table switch is needed |
| swtch.S | 31 / 31 | switch kernel threads: save ra, sp, s0..s11, load another set | keep: the one assembly file, and the key idea of switching stacks |
| kernel.ld | 35 / 35 | where the kernel's parts go; the trampoline page | keep, without the trampoline page |

Assembly after: `swtch.S` only, about 30 lines (from 4 files in C, 5 in
Odin). The user library's system call stubs stay (`li a7, N; ecall; ret`).

### Memory

| File | Lines C / Odin | What it does | Simplify |
|---|---|---|---|
| kalloc | 55 / 46 | free-page list; pages filled with junk on free and alloc | keep |
| vm | 350 / 293 | kernel page table (devices, code, data, kernel stacks, trampoline); Sv39 walk; user page tables (uvm*); copyin / copyout / copyinstr; lazy sbrk pages (vmfault) | two-level walk; the kernel mapped at the same high addresses in every page table (copy its top-level entries), so a trap needs no switch and copyin / copyout become a bounds check plus a copy; no lazy sbrk. About 150 lines |
| memlayout | 17 / 13 | addresses: UART, virtio, PLIC, KERNBASE, PHYSTOP, TRAMPOLINE, TRAPFRAME, KSTACK | the new map; no trampoline or trapframe pages |

### Traps, processes, locks, system calls

| File | Lines C / Odin | What it does | Simplify |
|---|---|---|---|
| trap | 126 / 126 | usertrap (syscalls, device interrupts, lazy page faults), prepare_return (stvec, the trapframe's kernel fields, sstatus, sepc), kerneltrap, devintr, clockintr | one `trap(frame)` for both modes; no prepare_return; devintr reads the pending register. About 60 lines |
| proc | 480 + 43 / 513 | per-CPU state, the process table, allocproc, proc_pagetable, fork, exit, wait, kill, scheduler, sched, yield, forkret, sleep / wakeup, procdump | keep every idea; one CPU (no cpus array, no cpuid, no `started`); no trapframe page (the frame is on the kernel stack). About 380 lines |
| spinlock | 61 + 5 / 53 | amoswap locks with push_off / pop_off, for several harts | one hart: a "lock" is interrupts off (push_off / pop_off). About 20 lines |
| sleeplock | 48 + 6 / 38 | locks a process sleeps on (buffers, inodes) | keep, simpler: a busy flag, sleep, wakeup |
| syscall | 124 + 22 / 121 | the table, argint / argaddr / argstr, fetchaddr / fetchstr, the TRACE build (Odin) | keep |
| sysproc | 94 / 59 | fork, exit, wait, kill, getpid, sbrk (eager or lazy), pause, uptime | keep; sbrk eager only |

### Devices and the console

| File | Lines C / Odin | What it does | Simplify |
|---|---|---|---|
| uart | 102 / 88 | 16550 setup, interrupt-driven output (uartwrite), polled output for printk, input | keep, fewer registers |
| console | 130 / 107 | line editing, echo, consoleread / consolewrite through devsw | keep |
| printk | 128 / 174 | formatted kernel output, panic | keep |
| plic | 32 / 29 | priorities, enables, claim / complete | gone: read the pending register |
| virtio_disk + virtio.h | 208 + 63 / 205 + 64 | feature negotiation, three-descriptor chains, the available and used rings, the interrupt | a simple block driver: write the block number, buffer address and command, sleep until the interrupt. About 60 lines |

### The file system

| File | Lines C / Odin | What it does | Simplify |
|---|---|---|---|
| bio + buf.h | 104 + 11 / 94 | the buffer cache: 30 blocks, LRU list, a sleep-lock each | keep; the LRU list could be a plain array scan |
| log | 191 / 154 | crash safety: begin_op / end_op, commit, recovery at boot | drop (or keep as a later lesson). Then every block write goes straight to the disk |
| fs + fs.h | 485 + 34 / 509 | blocks (balloc, bfree), inodes (iget, ilock, iput, bmap, itrunc, readi, writei), directories, paths (namei) | keep; drop ireclaim (it cleans up after a crash, which only matters with the log) |
| file + file.h | 142 + 32 / 147 | the open-file table, devsw, fileread / filewrite (writes split to fit the log) | keep; no splitting without the log |
| pipe | 132 / 116 | pipes | keep |
| sysfile | 433 / 395 | open, close, read, write, dup, fstat, link, unlink, mkdir, mknod, chdir, pipe, exec's argument copying | keep; no begin_op / end_op without the log |
| exec + elf.h | 132 + 32 / 133 + 35 | load an ELF program, the stack with argv, a guard page | keep |
| stat.h, fcntl.h, param.h, types.h | 37 / 9 | constants and types | keep what is used |

## Part 3: The design this points to

### A simple machine

| | RISC-V + xv6 today | Simple machine |
|---|---|---|
| Instructions | RV64IMAC + Zicsr + Zifencei | RV64IM |
| Harts | one or more | one |
| Modes | M, S, U, with delegation | kernel, user |
| Boot | entry.S makes a stack; start sets up M-mode and mret's into main | starts in kernel mode at 0x80000000, sp at the top of RAM |
| Control registers | 37 CSRs + 16 PMP registers | 6: status, cause, epc, tval, page-table base, kernel stack |
| Trap | the hardware saves pc, cause and mode; software saves 31 registers (two copies of that code) | the hardware pushes all registers + pc + status on the kernel stack; `iret` pops them |
| Paging | Sv39, 3 levels, a trampoline page, a page-table switch on every trap | 2 levels, the kernel mapped high in every address space |
| Interrupts | PLIC + CLINT + per-mode bits | one pending and one enable register; a timer with a compare register |
| Disk | virtio | a block device with 5 registers |
| Console | 16550 UART | the same UART, fewer registers |

### A simple OS (in Odin)

Keeps: processes, fork / exec / exit / wait / kill, sbrk, pause, uptime,
the scheduler, sleep and wakeup, a page table per process, inodes,
directories, paths, file descriptors, pipes, the console, the shell and
stock xv6's user programs (built with gcc for RV64IM).

Drops: machine mode, the trampoline, the trapframe page, spinlocks,
the PLIC and virtio drivers, lazy sbrk, the log and crash recovery.

Steps, each small with a `make check`: a spec, the emulator's new
machine mode, debugger views, then the kernel in eight steps (boot and
console; paging; traps and the timer; processes; user mode and system
calls; fork / exit / wait; the disk, buffer cache and file system;
exec, the shell and a small test suite).

### Open decisions

1. RISC-V instructions with the simple machine (recommended: the
   toolchains keep working), or a fully custom ISA (it needs its own
   compiler before any OS code can run).
2. Keep the file system log, or drop it for simplicity.
3. Control registers memory-mapped (no special instructions, no
   assembly in the kernel) or reached by `csrr` / `csrw` (the existing
   instructions and lessons, but a few lines of assembly or inline asm).
4. RV64 or RV32. RV32 removes the `W` instructions and halves the
   register width, but Odin's freestanding RISC-V target is 64-bit only.

### Decided (2026-12-04)

The simple versions live in [TinyLab](../TinyLab/README.md):

- RISC-V instructions, 32-bit: RV32IM. RV32 is simpler still (8-digit
  numbers, no `W` instructions, paging fits the address width), and gcc
  builds it (`-march=rv32im -mabi=ilp32`, with its libgcc).
- So the kernel, TinyOS, is in C: Odin has no 32-bit RISC-V target
  (as far as we know; not checked against its current release).
  The emulator stays in Odin, like RiscVLab's, so what a learner reads
  in it carries over to the full emulator.
- No debugger: a `--trace` and a crash report instead.
- The control registers stay RISC-V CSRs, with RISC-V's names, numbers
  and instructions (sstatus, stvec, sscratch, scause, stval, satp;
  Zicsr), with simpler contents, so what is learned carries over. The
  kernel uses a line of inline assembly per access.
- Not simplified further than needed: scause holds RISC-V's cause
  numbers, and paging is RISC-V's Sv32. The CPU still pushes the whole
  trap frame (the one big simplification kept).
- Proposed in the spec, not yet confirmed: no file system log.
