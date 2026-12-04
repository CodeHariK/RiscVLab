# The TinyLab machine

A 32-bit computer simple enough to learn an OS on. Its instructions are
RISC-V's (RV32IM), so gcc and binutils build programs for it. Everything
else is its own and small: two modes, six control registers, one trap
rule, two-level paging, three devices.

What is different from RISC-V, and why: [../../docs/simplification.md](../../docs/simplification.md).

## At a glance

| | |
|---|---|
| Instructions | RV32I + M, every instruction 4 bytes, plus `wfi` and `iret` |
| Registers | x0..x31, 32 bits each (x0 is always 0), and pc |
| Modes | kernel and user |
| Control registers | 6, at fixed addresses (no special instructions) |
| Traps | the CPU pushes every register on the kernel stack and jumps to one handler; `iret` pops them |
| Paging | two levels, 4 KB pages, 32-bit entries |
| Devices | interrupt controller + timer, UART, disk |
| RAM | 32 MB from 0x80000000 (`--ram` changes the size) |

## Memory map (physical addresses)

| Address | What |
|---|---|
| 0x80000000 .. 0x80000000 + RAM size | RAM |
| 0xF0000000 | control registers |
| 0xF0001000 | interrupt controller and timer |
| 0xF0002000 | UART |
| 0xF0003000 | disk |

Every register is 32 bits wide, at a 4-byte-aligned address. An access to
any other address is a fault (cause 4, 5 or 6).

## Starting

The emulator loads an ELF file and starts it with:

| | |
|---|---|
| mode | kernel |
| interrupts | off |
| paging | off (PTBR = 0) |
| pc | the ELF entry point |
| sp (x2) | the top of RAM |
| a0 (x10) | the RAM size in bytes |
| other registers | 0 |

So the first instruction can already call C: no assembly is needed to
make a stack.

## Instructions

RV32I and M, as the RISC-V unprivileged spec defines them:

| Group | Instructions |
|---|---|
| Arithmetic | add sub and or xor sll srl sra slt sltu, and the immediate forms addi andi ori xori slli srli srai slti sltiu |
| Upper immediates | lui auipc |
| Loads and stores | lb lh lw lbu lhu sb sh sw |
| Jumps and branches | jal jalr beq bne blt bge bltu bgeu |
| Multiply and divide (M) | mul mulh mulhsu mulhu div divu rem remu |
| System | fence (does nothing: one CPU), ecall, ebreak, wfi, iret |

- `iret` is encoded as RISC-V's `sret` (0x10200073), so the GNU assembler
  writes it as `sret`.
- `wfi` waits until an enabled interrupt is pending, even with
  interrupts off (it doesn't take the interrupt then: it only stops
  waiting).
- Not there: compressed instructions (C), atomics (A), floating point
  (F, D), CSR instructions (Zicsr), `fence.i`, `mret`. Each is an
  illegal instruction (cause 1).
- Loads and stores may be misaligned. A jump or branch to an address that
  isn't a multiple of 4 is a fault (cause 0).

## Modes

| Mode | Can do |
|---|---|
| kernel | everything: any address, the control registers, the devices, `iret`, `wfi` |
| user | only what its page table gives it (pages with U set); `iret` and `wfi` are illegal (cause 1) |

The machine starts in kernel mode. The only way from user mode to kernel
mode is a trap; the only way back is `iret`.

## Control registers (0xF0000000)

Plain memory addresses: the kernel reads and writes them with ordinary
loads and stores (in C, through a `volatile` pointer). User mode can't
reach them: no user page maps them.

| Offset | Name | Access | What |
|---|---|---|---|
| 0x00 | STATUS | read / write | bit 0: IE, interrupts on |
| 0x04 | CAUSE | read | why the last trap happened (below) |
| 0x08 | TVAL | read | the last trap's detail: the bad address, or the illegal instruction's bits |
| 0x0C | PTBR | read / write | page table base: the top-level table's physical address; 0 = paging off. Every write empties the TLB |
| 0x10 | KSTACK | read / write | the kernel stack a trap from user mode switches to (its top) |
| 0x14 | VECTOR | read / write | where every trap jumps |

## Traps

A trap is the CPU stopping what it does to run the kernel's handler:
because of an instruction (an exception) or a device (an interrupt).

| Cause | What | TVAL |
|---|---|---|
| 0 | jump or branch to a misaligned address | the address |
| 1 | illegal instruction | the instruction's bits |
| 2 | `ebreak` | 0 |
| 3 | `ecall` (a system call) | 0 |
| 4 | fetch fault: no page, not executable, not user's, or no memory there | the address |
| 5 | load fault | the address |
| 6 | store fault | the address |
| 8 | interrupt: a device wants attention (which: the interrupt controller's PENDING) | 0 |

An interrupt is taken between two instructions, when STATUS.IE is 1 and
some device is pending and enabled (PENDING & ENABLE != 0).

### What the CPU does on a trap

All of it in one step:

1. Choose the stack: from user mode, KSTACK; from kernel mode, the
   current sp.
2. Make room on it for a 144-byte trap frame (sp - 144).
3. Write the frame: pc, x1..x31 (x2 as it was before the trap) and the
   status word.
4. Set sp and a0 to the frame's address, so the handler is an ordinary
   C function: `void trap(struct trapframe *frame)`.
5. Switch to kernel mode, turn interrupts off, set CAUSE and TVAL, jump
   to VECTOR.

### The trap frame

| Offset | Holds |
|---|---|
| 0 | pc: the instruction that trapped (for an interrupt: the next to run). x0 is always 0, so its slot holds pc |
| 4 * n, n = 1..31 | xn: ra at 4, sp at 8, ..., a0 at 40, ..., t6 at 124 |
| 128 | status: bit 0 = IE before the trap, bit 1 = 1 if the trap came from user mode |
| 132 .. 143 | unused (keeps sp a multiple of 16) |

For a system call the saved pc is the `ecall` itself: the kernel adds 4
before returning, so the program goes on after it.

### iret

`iret` undoes a trap, from the frame at sp: it loads x1..x31 (sp last),
pc, the mode and IE from it. So the handler's end is: return from
`trap`, with sp back at the frame, and `iret`. The kernel's whole trap
entry in assembly:

```
vector:              # VECTOR points here; sp = a0 = the frame
    call trap
    sret             # iret
```

A new process starts the same way: the kernel builds a frame on its
kernel stack (the program's pc and sp, "from user mode", IE on) and
runs `iret` on it.

## Paging

With PTBR = 0, kernel mode uses physical addresses and user mode can't
access anything (every access faults). With PTBR set, every address is
translated through a two-level page table:

```
 31            22 21            12 11             0
|  top index     |  second index  |    offset      |
```

- The top-level table is one 4 KB page of 1024 entries, at PTBR. Each
  valid entry points to a second-level table: another page of 1024
  entries.
- A second-level entry maps one 4 KB page.
- An entry is 32 bits: the page's physical address, with flags in the
  low 12 bits (a page address always has those bits 0).

```
 31                         12 11      5   4   3   2   1   0
|   physical page address     | unused  | U | X | W | R | V |
```

| Flag | Meaning |
|---|---|
| V | valid: the entry is in use |
| R, W, X | the page may be read, written, run as code (second level only) |
| U | user mode may use the page (second level only) |

An access faults (cause 4, 5 or 6, the address in TVAL) when an entry on
the way is not valid, the page lacks R, W or X for the access, or user
mode touches a page without U. Kernel mode may use any valid page, U or
not, so the kernel can read a process's memory directly.

The CPU keeps recent translations (a TLB). After changing a page table,
write PTBR (even the same value) to empty it.

## Interrupt controller and timer (0xF0001000)

One bit per device in each register:

| Bit | Device |
|---|---|
| 0 | timer |
| 1 | UART |
| 2 | disk |

| Offset | Name | Access | What |
|---|---|---|---|
| 0x00 | PENDING | read | the devices asking for attention now |
| 0x04 | ENABLE | read / write | the devices allowed to interrupt |
| 0x08 | PERIOD | read / write | the timer: a tick every PERIOD instructions; 0 = off |
| 0x0C | TICK_ACK | write | any value: the timer's pending bit off (until the next tick) |

A device's pending bit goes off when the kernel deals with it at the
device: the UART when its waiting bytes are read, the disk when DONE is
acknowledged, the timer with TICK_ACK.

Time on this machine is counted in instructions, so every run is the
same. While the CPU waits in `wfi`, time jumps to the next interrupt.

## UART (0xF0002000)

The console: bytes out to the terminal, typed bytes in.

| Offset | Name | Access | What |
|---|---|---|---|
| 0x00 | DATA | read / write | write: send a byte (at once: there is no waiting). Read: the next typed byte, or 0 if none |
| 0x04 | STATUS | read | bit 0: a typed byte is waiting |
| 0x08 | CONTROL | read / write | bit 0: interrupt when a typed byte is waiting |

The UART's pending bit is on while a byte waits and CONTROL bit 0 is set.

## Disk (0xF0003000)

1024-byte blocks (the size xv6's file system uses), read and written
straight to and from RAM.

| Offset | Name | Access | What |
|---|---|---|---|
| 0x00 | BLOCK | read / write | the block number |
| 0x04 | ADDR | read / write | the physical address of a 1024-byte buffer in RAM |
| 0x08 | COMMAND | write | 1: read the block into the buffer; 2: write the buffer to the block |
| 0x0C | STATUS | read | bit 0: busy, bit 1: done, bit 2: error (a block past the end) |
| 0x10 | ACK | write | any value: DONE off, and the disk's pending bit with it |
| 0x14 | SIZE | read | the disk's size in blocks |

A command finishes some time later (the driver must not count on when):
then DONE is set and, if enabled, the disk interrupts. One command at a
time: a command while BUSY is ignored.

## What TinyOS does with it (a sketch, for the OS's own doc later)

- User programs live from 0 to 0x7FFFFFFF; the kernel maps RAM and the
  devices at their own addresses (0x80000000 and up) in every page
  table, without U. So a trap needs no page-table switch, and the kernel
  reads user memory directly once it has checked the address.
- `KSTACK` is set to the running process's kernel stack at each switch.
- The only assembly: the two-line trap entry above, and `swtch`, which
  saves one kernel thread's ra, sp and s0..s11 and loads another's.
