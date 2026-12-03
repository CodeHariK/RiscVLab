# Xv6Odin

A port of [xv6-riscv](https://github.com/mit-pdos/xv6-riscv) to Odin,
built freestanding for riscv64, one subsystem at a time, running on this
repo's emulator. Stock xv6 (`../tests/xv6`, built unchanged, which boots
and passes its own usertests on the emulator) is the reference for what
each piece does.

Layout: `kernel/` holds the kernel (the Odin package `kernel`, plus
`entry.S`, `riscv.S` and `kernel.ld`); user programs come later. Each
file is named after the xv6 file it ports (`start.odin` is
`kernel/start.c`, `riscv.odin` with `riscv.S` is `kernel/riscv.h`).

## Build and run

```
make            # build/kernel, an ELF starting at 0x80000000
make run        # on the emulator, the console in this terminal (Ctrl-A x quits)
make check      # boot the kernel and the TRACE kernel, check what they print
make TRACE=1    # a kernel that prints every system call (build/trace/kernel)
make debug      # open it in the step debugger: the Source tab shows the Odin code
```

The disk is stock xv6's file system image (`../tests/xv6/src/fs.img`,
from `../tests/xv6/fetch.sh` then `build.sh`), with its user programs;
the emulator works on a copy, so the image doesn't change.

Needs: the Odin compiler (Homebrew `odin`), the LLVM it is built with
(Homebrew `llvm@22`, which `odin` depends on: its `llc`), riscv64-elf
binutils, and the emulator built (`make -C ../emulator all debugger`).

## How Odin builds a kernel

Odin has a `freestanding_riscv64` target, and three things need help:

1. **The code model.** Odin compiles RISC-V code for the "medlow" model,
   whose addresses must lie within 2 GiB of 0; the kernel lives at
   0x80000000. So Odin writes LLVM IR (`-build-mode:llvm`) and LLVM's
   `llc` compiles it with `-code-model=medium` ("medany": every address is
   pc-relative, `auipc`), as xv6's C is compiled.
2. **Floating point.** Odin's RISC-V ABI is lp64d, so the target has F and
   D, but the emulator doesn't. xv6's C is built the same way and simply
   uses no floats; so does this kernel, and the Makefile checks the
   binary holds no floating-point instructions.
3. **The runtime.** No C runtime, no entry point, a nil allocator
   (`-no-crt -no-entry-point -default-to-nil-allocator`). Odin's runtime
   brings helpers the kernel never calls (some with floating-point code):
   each function gets its own section (`llc -function-sections`) and the
   linker drops the unused ones (`ld --gc-sections`).

**Optimization.** The kernel is built with Odin's `-o:minimal`, so every
procedure stays a procedure: the debugger can stop at `walk` or `kinit`
(`make debug`, then `--run-to kernel::walk` or a click in the
Disassembly), and stepping follows the source. `-o:speed` inlines most of
them into their callers and boots about 25% faster (`make
ODIN_OPT=-o:speed`). Either way Odin writes one IR module
(`-use-single-module`) for llc.

`entry.S` gives each hart a stack and calls `start` (start.odin), an
exported procedure with the C calling convention. `start` sets machine
mode up and `mret`s into `main` (main.odin), also a C-convention
procedure. Wherever the kernel is entered from assembly (`main`,
`kerneltrap` from kernelvec.S, `usertrap` from trampoline.S, `forkret`
from swtch.S), it first makes the Odin context the rest
of the kernel uses: `kernel_context()`, the runtime's defaults with
panics going to `kernel_panic`.

**CSRs.** xv6 reads and writes control and status registers with inline
assembly in `riscv.h`. Here each is a two-instruction function in
`riscv.S` (`r_mhartid: csrr a0, mhartid; ret`), which `riscv.odin`
declares in a `foreign` block: plain to read, and the same in the
debugger as any other call. A CSR instruction names its register in its
encoding, so each register needs a function of its own.

**printk and panic.** `printk(format, ..args)` takes xv6's formats (%d %u
%x %p %c %s %%) with Odin's variadic `..any`: each argument carries its
type, so xv6's %ld / %llx length letters are accepted but not needed.
Odin already has `panic("message")` (and `assert`), which calls the
context's `assertion_failure_proc`; main sets that to `kernel_panic`, so
xv6's `panic("kfree")` reads the same here and prints "panic: kfree".

**The first user program.** Until there is a file system to load
`/init` from (O7), pid 1 runs `initcode.S`: assembled into the kernel's
read-only data (between the symbols `initcode` and `initcode_end`), copied
into page 0 of its memory by `userinit`, and run there in user mode. It
runs at address 0, not where it was assembled, so it uses only
pc-relative code. It checks the results it gets (a wrong one makes
init exit, and the kernel panics), and `make TRACE=1` shows its system
calls:

```
pid 1 initcode: getpid() -> 1
pid 1 initcode: sbrk(4096, 2) -> 4096
pid 1 initcode: uptime() -> 1
pid 1 initcode: pause(2) -> 0
pid 1 initcode: uptime() -> 3
pid 1 initcode: fork() -> 2
pid 2 initcode: pause(1) -> 0
pid 2 initcode: exit(7)
pid 1 initcode: wait(4080) -> 2
pid 1 initcode: fork() -> 3
pid 1 initcode: pause(1) -> 0
pid 1 initcode: kill(3) -> 0
pid 3 initcode: pause(10) -> -1
pid 3 initcode: exit(-1)
pid 1 initcode: wait(4080) -> 3
pid 1 initcode: wait(0) -> -1
pid 1 initcode: dup(0) -> 1
pid 1 initcode: dup(0) -> 2
hello from user space
pid 1 initcode: write(1, 324, 22) -> 22
pid 1 initcode: read(0, 4016, 64) -> 3
...
```

The console is a device file: initcode does what init does, open
"console" and, when fs.img has none, mknod it (major CONSOLE) and open
it again, as fd 0. read and write on it go through devsw[CONSOLE] to
consoleread (a whole typed line) and consolewrite (uartwrite: the writer
sleeps until the UART's interrupt says each byte is out). Then initcode
sends hello through a file it makes on the disk (mkdir, chdir, open with
O_CREATE, link, unlink, fstat) and through a pipe:

```
hello from user space
you typed: hi
file: hello from user space
pipe: hello from user space
```

(A child's fork returns 0 through forkret, not syscall, so the trace
doesn't show it.)

## Progress

- [x] O1 skeleton: builds, boots ("xv6odin kernel is booting"), runs in
      the debugger with its source
- [x] O2 start: machine-mode setup (delegation, PMP, the Sstc timer,
      tp = hart id), mret into main in supervisor mode
- [x] O3 console and printk: the UART set up, consputc, printk (%d %u %x
      %p %c %s), panic, spinlocks (amoswap.w.aq / fence + store) with
      push_off / pop_off
- [x] O4 the page allocator (kalloc, kfree, the junk fill), the kernel
      page table (kvmmake: devices, code R X, data and RAM R W), paging on
      (kvminithart); walk, walkaddr, mappages
- [x] O5 traps in the kernel (kernelvec, kerneltrap, devintr), timer
      interrupts (clockintr, stimecmp), the PLIC, the UART's interrupt
      and the console's input (consoleintr: line editing, echo); wakeup
      and procdump are empty until there are processes
- [x] O6 processes, the scheduler, user mode
  - [x] O6a the process table, a kernel stack per process (with a guard
        page), swtch, scheduler / sched / yield, sleep / wakeup, a timer
        interrupt yielding; pid 1 runs only its kernel half and sleeps on
        ticks
  - [x] O6b user mode: the trampoline, user page tables (uvm*, copyin,
        copyout, lazy sbrk pages: vmfault), usertrap / prepare_return,
        system calls (getpid, sbrk, pause, uptime; make TRACE=1), initcode
  - [x] O6c fork (uvmcopy), exit (reparent, ZOMBIE), wait, kill
  - [x] O6d the console as a device file (file.odin: the file table,
        devsw; consoleread / consolewrite, uartwrite), read, write, dup,
        close: "hello from user space"
- [ ] O7 the file system and the virtio disk
  - [x] O7a the virtio disk driver, sleep-locks, the buffer cache; fsinit
        reads the superblock (make TRACE=1 prints it)
  - [x] O7b the log (begin_op, end_op, log_write, recovery), blocks
        (balloc, bfree), inodes (iget, ilock, iput, readi, writei, bmap,
        itrunc), directories (dirlookup, dirlink), paths (namei,
        nameiparent); a process's current directory. make TRACE=1 looks
        up /init and /README
  - [x] O7c files on disk and pipes in the file table (pipe.odin); open,
        fstat, mknod, mkdir, chdir, link, unlink, pipe, sync; copyinstr,
        argstr
  - [ ] O7d exec: stock /init from the disk, and sh's prompt
- [ ] O8 stock xv6's user programs (init, sh, ls, ...), then usertests
