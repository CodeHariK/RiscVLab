# The TinyLab machine

A 32-bit computer simple enough to learn an OS on. Its instructions are
RISC-V's (RV32IM), so gcc and binutils build programs for it. Everything
else is RISC-V made smaller: two modes, six CSRs (with RISC-V's names
and numbers), one trap rule, two-level paging, three devices.

What is different from RISC-V, and why: [../../docs/simplification.md](../../docs/simplification.md).

## At a glance

| | |
|---|---|
| Instructions | RV32I + M + Zicsr (the CSR instructions), every instruction 4 bytes, plus `wfi` and `iret` |
| Registers | x0..x31, 32 bits each (x0 is always 0), and pc |
| Modes | kernel and user |
| Control registers | 6 CSRs: sstatus, stvec, sscratch, scause, stval, satp |
| Traps | the CPU pushes every register on the kernel stack and jumps to one handler; `iret` pops them |
| Paging | RISC-V's Sv32: two levels, 4 KB pages (and 4 MB megapages), 32-bit entries |
| Devices | interrupt controller + timer, UART, disk |
| RAM | 32 MB from 0x80000000 (`--ram` changes the size) |

## Memory map (physical addresses)

| Address | What |
|---|---|
| 0x80000000 .. 0x80000000 + RAM size | RAM |
| 0xF0001000 | interrupt controller and timer |
| 0xF0002000 | UART |
| 0xF0003000 | disk |

Every register is 32 bits wide, at a 4-byte-aligned address. An access to
any other address is an access fault (scause 1, 5 or 7).

## Starting

The emulator loads an ELF file and starts it with:

| | |
|---|---|
| mode | kernel |
| interrupts | off |
| paging | off (satp = 0) |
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
| CSRs (Zicsr) | csrrw csrrs csrrc csrrwi csrrsi csrrci (and the assembler's csrr, csrw, csrs, csrc) |
| System | fence (does nothing: one CPU), ecall, ebreak, wfi, iret, sfence.vma |

- `iret` is encoded as RISC-V's `sret` (0x10200073), so the GNU assembler
  writes it as `sret`.
- `wfi` waits until an enabled interrupt is pending, even with
  interrupts off (it doesn't take the interrupt then: it only stops
  waiting).
- `sfence.vma` empties the TLB (its operands are ignored: it empties all
  of it).
- Not there: compressed instructions (C), atomics (A), floating point
  (F, D), `fence.i`, `mret`. Each is an illegal instruction (cause 2).
- Loads and stores may be misaligned. A jump or branch to an address that
  isn't a multiple of 4 is a fault (cause 0).

Cause numbers here and below are RISC-V's, as `scause` holds them.

## Modes

RISC-V's supervisor mode (S) and user mode (U), called kernel and user
here. There is no machine mode (M).

| Mode | Can do |
|---|---|
| kernel | the CSRs, `iret`, `wfi`, `sfence.vma`, and the memory its page table allows (all of it with paging off) |
| user | the memory its page table allows (pages with U set); with paging off, all of it, as in RISC-V without memory protection. The CSR instructions, `iret`, `wfi` and `sfence.vma` are illegal (cause 2) |

The machine starts in kernel mode. The only way from user mode to kernel
mode is a trap; the only way back is `iret`. (TinyOS turns paging on
before it runs any user program: with paging off nothing protects the
kernel.)

## Control registers (CSRs)

Six CSRs (control and status registers), read and written with RISC-V's
CSR instructions, by RISC-V's names and numbers for the supervisor's
registers, so what is learned here carries over to RISC-V. Their
contents are simpler than RISC-V's: TinyLab has no machine mode, and the
CPU saves the trap's pc, mode and SIE in the trap frame (below) instead
of in sepc and sstatus.

| Number | Name | What |
|---|---|---|
| 0x100 | sstatus | bit 1: SIE, interrupts on; bit 18: SUM, kernel mode may use user pages (RISC-V's bits); the other bits read 0 |
| 0x105 | stvec | where every trap jumps (bits 1..0 read 0: RISC-V's "direct" mode only) |
| 0x140 | sscratch | the kernel stack a trap from user mode switches to (its top) |
| 0x142 | scause | why the last trap happened (below) |
| 0x143 | stval | the last trap's detail: the bad address, or the illegal instruction's bits |
| 0x180 | satp | paging: bit 31 MODE (1 = Sv32, 0 = off), bits 21..0 the top-level table's physical page number (its address / 4096). Bits 30..22 (RISC-V's ASID) read 0 |

The instructions read the old value into rd and write the new one, all in
one step:

| Instruction | Does | Assembler shorthand |
|---|---|---|
| csrrw rd, csr, rs1 | rd = csr; csr = rs1 | csrw csr, rs1 (rd = x0) |
| csrrs rd, csr, rs1 | rd = csr; csr = csr OR rs1 (sets bits) | csrr rd, csr (rs1 = x0); csrs csr, rs1 |
| csrrc rd, csr, rs1 | rd = csr; csr = csr AND NOT rs1 (clears bits) | csrc csr, rs1 |
| csrrwi, csrrsi, csrrci | the same with a 5-bit constant (0..31) in place of rs1 | csrwi, csrsi, csrci |

csrrs and csrrc with rs1 = x0 (or a constant 0) only read. All six CSRs
can be written. A CSR number not in the table, or any CSR instruction in
user mode, is an illegal instruction (cause 2).

In C, each access is one line of inline assembly:
`asm volatile("csrw stvec, %0" : : "r"(vector));`.

## Traps

A trap is the CPU stopping what it does to run the kernel's handler:
because of an instruction (an exception) or a device (an interrupt).

scause holds RISC-V's numbers. The top bit (bit 31) says it was an
interrupt.

| scause | What | stval |
|---|---|---|
| 0 | instruction address misaligned: a jump or branch to an address that isn't a multiple of 4 | the address |
| 1 | instruction access fault: pc where there is no RAM | the address |
| 2 | illegal instruction | the instruction's bits |
| 3 | breakpoint: `ebreak` | 0 |
| 5 | load access fault: no RAM or device register there | the address |
| 7 | store access fault | the address |
| 8 | `ecall` from user mode (a system call) | 0 |
| 9 | `ecall` from kernel mode | 0 |
| 12 | instruction page fault (paging below) | the address |
| 13 | load page fault | the address |
| 15 | store page fault | the address |
| 0x80000005 | interrupt: the timer | 0 |
| 0x80000009 | interrupt: a device, the UART or the disk (which: the interrupt controller's PENDING) | 0 |

An interrupt is taken between two instructions, when sstatus.SIE is 1 and
some device is pending and enabled (PENDING & ENABLE != 0).

While stvec is 0 (no handler yet), a trap stops the machine instead, and
tinyemu reports it: the cause, stval and the registers. Small test
programs end that way, with `ebreak`.

### What the CPU does on a trap

All of it in one step:

1. Choose the stack: from user mode, sscratch; from kernel mode, the
   current sp.
2. Make room on it for a 144-byte trap frame (sp - 144).
3. Write the frame: pc, x1..x31 (x2 as it was before the trap) and the
   status word.
4. Set sp and a0 to the frame's address, so the handler is an ordinary
   C function: `void trap(struct trapframe *frame)`.
5. Switch to kernel mode, turn interrupts off (SIE = 0), set scause and
   stval, jump to stvec.

### The trap frame

| Offset | Holds |
|---|---|
| 0 | pc: the instruction that trapped (for an interrupt: the next to run). x0 is always 0, so its slot holds pc |
| 4 * n, n = 1..31 | xn: ra at 4, sp at 8, ..., a0 at 40, ..., t6 at 124 |
| 128 | status, with sstatus's bit names: bit 5 SPIE = SIE before the trap; bit 8 SPP = the mode it came from (1 kernel, 0 user) |
| 132 .. 143 | unused (keeps sp a multiple of 16) |

For a system call the saved pc is the `ecall` itself: the kernel adds 4
before returning, so the program goes on after it.

### iret

`iret` undoes a trap, from the frame at sp: it loads x1..x31 (sp last),
pc, the mode (SPP) and SIE (SPIE) from it. In user mode it is an illegal
instruction; with sp not pointing at RAM it is a load access fault, and
nothing changes. So the handler's end is: return from
`trap`, with sp back at the frame, and `iret`. The kernel's whole trap
entry in assembly:

```
vector:              # stvec points here; sp = a0 = the frame
    call trap
    sret             # iret
```

A new process starts the same way: the kernel builds a frame on its
kernel stack (the program's pc and sp, "from user mode", SIE on) and
runs `iret` on it.

## Paging

RISC-V's Sv32. With satp's MODE 0, paging is off: every address is
physical. With MODE 1, every fetch, load and store, in kernel mode and
in user mode, is translated through a two-level page table:

```
 31            22 21            12 11             0
|    VPN[1]      |    VPN[0]      |    offset      |
```

- The top-level table is one 4 KB page of 1024 entries, at satp's
  physical page number. VPN[1] picks an entry in it.
- An entry there either points to a second-level table (another page of
  1024 entries, picked by VPN[0]), or maps a whole 4 MB megapage itself.
- A second-level entry maps one 4 KB page.
- An entry is 32 bits:

```
 31            20 19          10 9   8 7   6   5   4   3   2   1   0
|    PPN[1]      |    PPN[0]    | RSW | D | A | G | U | X | W | R | V |
```

The PPN (bits 31..10) is the physical page number: the page's address
divided by 4096, so the address is (entry >> 10) << 12.

| Flag | Meaning |
|---|---|
| V | valid: the entry is in use |
| R, W, X | the page may be read, written, run as code. All three 0: the entry points to the next table |
| U | user mode may use the page. Kernel mode may read and write it only with sstatus.SUM set, and never run it |
| A, D | accessed, dirty: the CPU sets A when the page is used and D when it is written |
| G, RSW | global, and two bits for the kernel's own use: the CPU ignores them |

A translation faults (scause 12 fetch, 13 load, 15 store; the address in
stval) when an entry on the way isn't valid, has W without R, the page
lacks R, W or X for the access, the mode can't use it (U, SUM above), or
a megapage's PPN[0] isn't 0.

The CPU keeps recent translations (a TLB). After changing a page table
or satp, run `sfence.vma` to empty it, as on RISC-V.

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
  (with sstatus.SUM set) reads user memory directly once it has checked
  the address.
- `sscratch` is set to the running process's kernel stack at each switch.
- The only assembly: the two-line trap entry above, `swtch`, which saves
  one kernel thread's ra, sp and s0..s11 and loads another's, and one
  line of inline assembly per CSR access.
