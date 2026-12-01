# Devices

The hardware around the CPU that programs talk to: how they reach it
(memory-mapped I/O), each device the emulator has so far, and the ones
coming next. Same format as instructions.md. The devices copy QEMU's
`virt` board, at the same addresses (see memory-map), so programs
written for QEMU (and later xv6) use them unchanged.

## mmio - Memory-mapped I/O

*how a program talks to a device*

Does: a device's registers sit at addresses of their own, outside RAM. A program reads and writes them with ordinary loads and stores: there are no special I/O instructions in RISC-V.

How it works: the bus looks at every address. RAM addresses go to memory; an address in a device's range goes to that device, which decides what a load returns and what a store does:
```
            load / store at an address
  hart  ------------------------------->  bus
                                           |
          0x80000000 - 0x87ffffff  --------+-->  RAM (128 MiB)
          0x02000000 - 0x0200ffff  --------+-->  CLINT
          0x0c000000 - 0x0fffffff  --------+-->  PLIC
          0x10000000 - 0x100000ff  --------+-->  UART
          0x10001000 - 0x10001fff  --------+-->  virtio disk
          anything else            --------+-->  access fault
```
- a store can make something happen: storing to the UART's THR sends a byte.
- a load can change the device: loading the UART's RBR takes the received byte out of it, so the next load gets the next one.
- some registers mean different things for loads and stores (offset 0 of the UART is RBR to a load, THR to a store).

Emulator: a device decides which access sizes it accepts (the UART only bytes); anything else raises a load or store access fault. Instructions can't be fetched from a device: that raises Instruction_Access_Fault. Atomics (lr, sc, the AMOs) work only on RAM: on a device they raise an access fault. Undo asks the device to put back its own state, so stepping back over a store to THR takes the byte back off the Console instead of sending another.

Watch out: device registers are not memory. Reading back what you wrote may give something else, and reading the same register twice may give two different values. Compilers must not cache or reorder these accesses: C code uses `volatile` for them.

Related: uart, memory-map, lbu, sb

## polling - Polling (busy-waiting)

*asking a device again and again*

Does: the program waits for a device by reading its status register in a loop until a bit says it is ready, then acts. No timer is involved: the device keeps time with its own clock and flips the bit when it is ready; the program only keeps asking.

How it works: lesson 19 waits for the UART like this:
```
wait:
lbu   t1, 5(s0)          # read LSR
andi  t1, t1, 0x20       # THRE: ready for the next byte?
beqz  t1, wait           # not yet: ask again
sb    t0, 0(s0)          # ready: send the byte
```
On real hardware a byte takes about 87 microseconds at 115200 baud, so this loop may run some 100,000 times per byte. Receiving is the same with LSR bit 0 (DR).

For: the simplest way to use a device, and the only one before interrupts are set up: early boot, a kernel's panic message, tiny programs.

Emulator: the UART sends at once, so THRE is always 1 and the loop never repeats. The loop is still needed on real hardware.

Watch out: while it polls, the CPU does nothing else. Real systems poll less with FIFOs (the 16550 queues 16 bytes, turned on through FCR, lesson 20) and not at all with interrupts: the device tells the CPU when it is ready (see interrupt).

Related: interrupt, uart, mmio

## uart - The UART (serial port)

*device at 0x10000000, an NS16550A*

Does: sends and receives bytes, one at a time: the console of a computer without a screen. Everything a program prints goes through it; later, xv6 reads the keyboard through it too.

How it works: 8 one-byte registers, at offsets 0 to 7 from 0x10000000:
| Offset | Load | Store |
|---|---|---|
| 0 | RBR: the next received byte | THR: send a byte |
| 1 | IER: interrupt enable | IER |
| 2 | ISR: interrupt status | FCR: FIFO control |
| 3 | LCR: line control | LCR |
| 4 | MCR: modem control | MCR |
| 5 | LSR: line status | (ignored) |
| 6 | MSR: modem status | (ignored) |
| 7 | SCR: scratch, free to use | SCR |
To print a byte: wait until LSR bit 5 (THRE, "transmit holding register empty") is 1, then store the byte to THR. To read one: wait until LSR bit 0 (DR, "data ready") is 1, then load RBR.

Fields:
- LSR bit 0, DR: a received byte is waiting in RBR.
- LSR bit 5, THRE: THR can take the next byte.
- LSR bit 6, TEMT: everything has been sent.
- LCR bit 7, DLAB: offsets 0 and 1 become the divisor latch (DLL, DLM), which sets the baud rate. Drivers set it first, then clear DLAB.
- IER bit 0: interrupt when a byte is received. IER bit 1: interrupt when THR is empty (ready to send).

Interrupts, instead of polling LSR: the UART raises its interrupt line when an enabled event is pending, and ISR says which one to handle:
| ISR bits 3..0 | Pending | Ends when |
|---|---|---|
| 0x04 | received data (IER bit 0) | RBR has been read until empty |
| 0x02 | THR empty, ready to send (IER bit 1) | ISR is read while it names it, or a byte is sent |
| 0x01 | nothing | |
Received data comes first. The THR-empty interrupt is an event: it starts when THR empties, and when IER bit 1 is turned on while THR is empty, which is how a driver asks to be told it may send. xv6 turns both on: received data brings the keyboard in, THR empty tells it to send the next queued byte.

Emulator: sending is instant, so THRE is always 1 and the byte appears at once: in the Console tab of the debugger, and on stdout with rvemu. A THR-empty interrupt therefore starts right after every byte sent. The baud rate changes nothing (there is no wire). Only byte loads and stores are allowed, as on the real chip. The interrupt line (uart_interrupt, devices/uart.odin) is the PLIC's source 10 (see plic). Undo puts a handled THR-empty interrupt back. Received bytes come from rvemu --input "text", or a lesson's "# Input:" line (the debugger loads it when the lesson opens); typing into the Console tab will come with xv6's shell. Those bytes are given before the program starts, but a driver begins by emptying the receive FIFO (FCR bit 1; xv6's uartinit does), which would throw them away. So they count as typed for a program that listens: they arrive in the FIFO when it first turns on the received-data interrupt (IER bit 0) or reads LSR (a polling driver; that read still shows DR = 0, the next one sees the byte), and a FIFO clear before then drops nothing. After that, bytes given arrive at once. Undo puts the "listening" back too. With xv6, `rvemu kernel --disk fs.img --input "ls\n"` runs ls in its shell (make xv6 checks it); the console echoes the typed line as soon as it arrives, during boot, as typing ahead does. The Devices tab says when bytes are still waiting to arrive ("nothing received yet: 2 typed, arriving once the program listens"). For typing live, `rvemu kernel --disk fs.img --console` connects the terminal to the UART, as QEMU's -nographic does (cli/live_console.odin): stdin goes in raw mode, so every key goes straight to the program (Enter as '\r', Backspace as 0x7f, Ctrl-C too; the program does the echoing), and Ctrl-A x quits and puts the terminal back (Ctrl-A Ctrl-A types one Ctrl-A). From a pipe, the bytes are typed as they come.

Watch out: a real UART sends slowly (a byte takes about 87 microseconds at 115200 baud), far slower than the CPU. A program that stores to THR without checking THRE loses bytes on real hardware, even though it works here.

Related: mmio, polling, interrupt, plic, memory-map

Example:
```
li    s0, 0x10000000     # the UART
wait:
lbu   t1, 5(s0)          # LSR
andi  t1, t1, 0x20       # THRE?
beqz  t1, wait           # not ready: ask again
li    t0, 'A'
sb    t0, 0(s0)          # THR: send 'A'
```

## clint - The CLINT (timer and software interrupts)

*device at 0x02000000, the core-local interruptor*

Does: gives every hart a clock that keeps counting, an alarm on it ("interrupt me when the clock reaches X"), and a way for one hart to interrupt another. It is the timer of a RISC-V board.

How it works: three kinds of memory-mapped registers, at 0x02000000 + offset:
| Offset | Register | Size | What it does |
|---|---|---|---|
| 0x0000 | msip (one per hart) | 4 bytes | write 1: send that hart a software interrupt (MSI, mip bit 3) |
| 0x4000 | mtimecmp (one per hart) | 8 bytes | the alarm: while mtime >= mtimecmp, a timer interrupt is pending (MTI, mip bit 7) |
| 0xbff8 | mtime | 8 bytes | the clock: counts up at a fixed rate (10 MHz on QEMU), shared by all harts |
A timer interrupt, step by step:
1. The kernel reads mtime and writes mtimecmp = mtime + 1000000 (0.1 s at 10 MHz).
2. It goes on running. The CLINT compares the two on every tick.
3. When mtime reaches mtimecmp, the CLINT sets mip.MTIP. If mie.MTIE and mstatus.MIE are on, the hart traps between two instructions, with mcause 0x8000000000000007.
4. The handler sets the next alarm (mtimecmp += 1000000), which clears MTIP, and returns with `mret`.
MTIP stays 1 for as long as mtime >= mtimecmp: the only way to stop the interrupt is to move the alarm on (or turn MTIE off).
The path from the device to the trap:
```
  CLINT (device)                   hart (CSRs)
  mtime >= mtimecmp  ---wire--->   mip.MTIP      the device asks       \
                                   mie.MTIE      software allows it     > all on?
                                   mstatus.MIE   interrupts are on     /
                                                      |
                                                      | yes: at the next instruction boundary
                                                      v
                                   trap: mepc   = the next instruction (not run yet)
                                         mcause = 0x8000000000000007
                                         pc     = mtvec (vectored: + 4 * 7)
```

For:
- preemptive multitasking: without a timer, a program that never makes a system call keeps the CPU for ever. The timer interrupt gives the kernel control back every few milliseconds, so it can switch to another program. xv6's scheduler and its sleep() depend on it.
- msip: one hart wakes another (multi-core: "wake up", "flush your TLB").

Emulator: msip, mtimecmp and mtime, for one hart; 4- and 8-byte accesses (the 8-byte registers also as two 4-byte halves). mtime counts steps rather than wall-clock time (see emulator-time): it is the step clock plus an offset that writing mtime changes, so a timer interrupt arrives at exactly the same instruction on every run, and Prev steps back over it. mtimecmp starts as all ones (no alarm). The Devices tab shows the three registers and counts down "timer interrupt pending in N steps". The time CSR reads the same mtime (see time). Lesson 21.

Watch out: xv6 today doesn't use mtimecmp from its kernel. It uses the Sstc extension: the supervisor-mode kernel sets its own alarm in the stimecmp CSR, and reads the clock with the time CSR (rdtime), which mirrors mtime. Older xv6 set mtimecmp from a small machine-mode handler instead. Either way the clock is the CLINT's mtime.

Related: timebase, emulator-time, interrupt, interrupt-sources, mie mip, mmio, memory-map

## plic - The PLIC (platform-level interrupt controller)

*device at 0x0c000000*

Does: gathers the interrupt lines of every device (the UART, the disk, ...) and passes them to the harts: one interrupt per hart per mode (MEIP for machine mode, SEIP for supervisor mode), and a register that says which device it was.

How it works: each device's line is a numbered source (QEMU's virt board: 1 the virtio disk, 10 the UART). For each source, a priority; for each context (one hart in one mode), which sources it wants, and a threshold:
| Offset (from 0x0c000000) | Register | What it does |
|---|---|---|
| 0x000000 + 4 * source | priority | 0 never interrupts; 1..7, higher first |
| 0x001000 | pending | a bit per source: its line is high and it isn't being handled (read-only) |
| 0x002000 + 0x80 * context | enable | a bit per source this context wants |
| 0x200000 + 0x1000 * context | threshold | only priorities above it interrupt |
| 0x200004 + 0x1000 * context | claim / complete | read: which source, and it's being handled; write it back: done |
Context 0 is hart 0 in machine mode (drives MEIP), context 1 hart 0 in supervisor mode (drives SEIP). A context's wire is high while some source is pending, enabled for it, and above its threshold. One interrupt, step by step, as xv6 does it:
```
  UART line high (a key arrived)     source 10 pending
  enabled for context 1, priority 1 > threshold 0      -> SEIP = 1
  kernel trap, scause = 0x8000000000000009 (supervisor external)
  irq = lw claim       -> 10; source 10 is in service: not pending, SEIP = 0
  uartintr(): read the bytes from RBR (the UART's line drops)
  sw irq, complete     -> 10 is done; if its line were still high, pending again
```
Claiming takes the highest-priority source (the lowest number on a tie) out of the pending set until it is completed, so a device can't interrupt its own handler, and each source is handled once per interrupt.

For: every device interrupt in xv6 (the keyboard through the UART, the disk) arrives this way: plicinit sets the priorities, plicinithart enables sources 1 and 10 for the supervisor context with threshold 0, and devintr claims, calls the driver and completes. Lesson 30 does the same for two typed bytes.

Emulator: sources 1..31 (QEMU's virt has more, for PCI), one hart (contexts 0 and 1), 4-byte accesses only, priorities and thresholds of 3 bits. Pending follows each source's line while it isn't in service, so a device's line dropping takes its pending bit with it. Complete is ignored unless the source is enabled for that context, as the spec says. Peeking at claim (the debugger) claims nothing. Undo restores priorities, enables, thresholds and what is in service. The UART is wired to source 10, the virtio disk to 1. mip.SEIP reads as the PLIC's wire OR what software wrote (see mie mip). The Devices tab shows each source that is wired or set up ("uart: line high, pending; enabled for S; priority 1"), the pending bits, and for each context its enables, its threshold and what a claim would return ("a claim returns 10 (uart): SEIP = 1"); the step details name the registers ("plic claim[1]").

Watch out: a handler that never completes leaves that source in service: the device can interrupt again only after complete. And completing before handling the device just raises the same interrupt again.

Related: uart, clint, virtio, interrupt, interrupt-sources, mie mip, mmio, memory-map

## virtio - The virtio disk

*device at 0x10001000*

Does: a disk the kernel reads and writes in 512-byte sectors. Virtio is a standard for devices that emulators offer to guests: instead of copying the registers of a real disk controller, the device and the driver agree on a few registers and on queues of requests in RAM. QEMU's virt board has this one (virtio over MMIO, version 2), and xv6's virtio_disk.c is its driver.

How it works: the registers, 4 bytes each (offsets from 0x10001000):
| Offset | Register | What it does |
|---|---|---|
| 0x000 | magic | 0x74726976, "virt" in little-endian ASCII |
| 0x004 | version | 2 |
| 0x008 | device ID | 2: a block device (a disk); 0: nothing here |
| 0x00c | vendor ID | 0x554d4551, "QEMU" |
| 0x010 / 0x014 | device features / select | the features the device offers, 32 at a time (select 0 or 1) |
| 0x020 / 0x024 | driver features / select | the features the driver wants |
| 0x030 | queue select | which queue the next registers mean (only 0 here) |
| 0x034 | queue num max | the largest queue: 8; 0 means no such queue |
| 0x038 | queue num | the queue size the driver picked |
| 0x044 | queue ready | 1 once the queue is set up |
| 0x050 | queue notify | write: "there are new requests in queue N" |
| 0x060 / 0x064 | interrupt status / ack | why the device interrupted; write the bits back to clear them |
| 0x070 | status | how far the setup has got (below); write 0 to reset |
| 0x080 / 0x084 | queue desc low / high | address of the descriptor table |
| 0x090 / 0x094 | queue driver low / high | address of the available ring (the driver writes it) |
| 0x0a0 / 0x0a4 | queue device low / high | address of the used ring (the device writes it) |
| 0x100 | config: capacity | the disk's size in sectors, 8 bytes |
The setup, step by step, as xv6's virtio_disk_init does it:
```
  read magic, version, device ID, vendor     is it a virtio disk?
  status = 0                                 reset
  status |= ACKNOWLEDGE (1)                  "I see a device"
  status |= DRIVER (2)                       "I know how to drive it"
  read device features, write driver features (the ones it wants)
  status |= FEATURES_OK (8); read it back    still set: the device agrees
  queue select = 0; read queue num max       0 would mean no queue
  queue num = 8; the three addresses; queue ready = 1
  status |= DRIVER_OK (4)                    ready for requests
```
Then the requests. The queue is three arrays in RAM that the driver allocated and gave the addresses of:
```
  descriptor table   16 bytes each: address u64, length u32, flags u16, next u16
                     flags: 1 NEXT (the chain goes on at `next`), 2 WRITE (the device writes this buffer)
  available ring     flags u16, idx u16, ring[8] u16      the driver adds a chain's first descriptor
  used ring          flags u16, idx u16, ring[8] {id u32, length u32}    the device adds what it finished
```
One disk read, as xv6's virtio_disk_rw does it (block 5 is sectors 10 and 11):
```
  desc 0  header: type 0 (read), sector 10     16 bytes   NEXT          device reads
  desc 1  b->data                              1024 bytes NEXT WRITE    device writes
  desc 2  status byte (xv6 puts 0xff there)    1 byte     WRITE         device writes
  avail ring[idx % 8] = 0; avail idx += 1; sw 0, queue notify
  the device: copies sectors 10-11 into b->data, status = 0,
              used ring[used idx % 8] = {0, 1025}; used idx += 1; interrupt status bit 0 -> PLIC source 1
  the kernel: devintr claims 1, virtio_disk_intr acks the interrupt, sees used idx moved,
              reads status 0, wakes the process waiting for the block
```
Idx in both rings only counts up (wrapping at 65536); the slot is idx % 8. The device remembers how far it has got in the available ring, so one notify does every request added since the last one. The status byte says how it went: 0 done, 1 I/O error (sectors past the end of the disk), 2 unsupported (any type but read or write).

For: xv6 keeps its whole file system on this disk: every file read or write ends up as a request here. `rvemu --disk fs.img` attaches an image file as the disk; a lesson names its image in a "# Disk:" header line, and the debugger attaches it when the lesson opens. Lesson 31 sets the disk up and reads one block, as xv6 does.

Emulator: one queue (0) of up to 8 entries, a disk held in memory (the image is copied in; nothing is written back to the file). Only the VERSION_1 feature (bit 32) is offered; a driver asking for anything else gets FEATURES_OK cleared, as the spec says. Without a disk, device ID reads 0 and queue num max 0, like QEMU's empty slots. The registers take 4-byte accesses only, the config space any size; capacity is read-only. Reads change nothing. A request is done at once, inside the store to queue notify, and the interrupt is up before the next instruction: the disk takes no time. The driver's NO_INTERRUPT flag (available ring flags bit 0) is obeyed. A request that makes no sense (an address outside RAM, a chain longer than the queue, which means it loops, a header the device would write or a status it would read, a data buffer the wrong way round) sets DEVICE_NEEDS_RESET (64) in status and the queue stops until a reset. The device writes RAM and the disk directly (devices/virtio_queue.odin), so undo can't use the step's own record: the device keeps a log of the bytes it overwrote, and stepping back over a notify puts them back, in RAM and on the disk, along with the used ring and the registers. In the debugger that log only grows (like the Console output). The Devices tab shows every register with what its value means ("ACKNOWLEDGE DRIVER FEATURES_OK DRIVER_OK: running", "available ring: idx 3 (requests added; the device has done 3, none waiting)"), and once queue 0 is set up, the last request done ("read sectors 10-11 (1024 bytes) into 0x87f4a000: status 0, done"), the next one waiting, and the descriptor table; the step details name the registers ("virtio queue_notify").

Watch out: the queue and buffer addresses are physical: the device doesn't go through the page table, so a kernel with paging on must hand it physical addresses (xv6 maps the kernel at the same addresses, so its pointers already are). Writes by the device don't break an lr / sc reservation here. And the spec has the driver add the status bits in order, with only reset (0) clearing them; the emulator keeps whatever is written, so a driver that skips a step works here and may fail on QEMU.

Related: plic, mmio, memory-map, interrupt

## timebase - Where the clock's ticks come from

*a quartz crystal on the board*

Does: drives mtime. The board has a quartz crystal oscillator that ticks at a steady, known rate: the timebase. Common rates are 32.768 kHz (the classic watch crystal), 1 MHz or 10 MHz; QEMU's virt board says 10 MHz.

How it works: inside the CLINT:
1. mtime is a 64-bit counter that adds 1 on every timebase tick. At 10 MHz it would take about 58,000 years to wrap round.
2. A comparator checks mtime >= mtimecmp all the time. Its output is a wire into the hart, and that wire is mip.MTIP: nothing is sent, the bit simply stays 1 while the condition holds.
3. The hart checks for pending interrupts at every instruction boundary. Once MTIP is 1 and the interrupt is enabled, the next boundary becomes a trap.
So the interrupt fires at the time set in mtimecmp, at the first instruction boundary after that tick: a few nanoseconds late, nothing next to a 100 ns tick.

For: keeping time that doesn't depend on the CPU. The timebase is kept separate from the CPU's own clock on purpose: the CPU slows down to save power or speeds up under load, but time must not. Software learns the rate from the device tree (timebase-frequency); xv6 simply assumes "1,000,000 ticks is about 0.1 s on QEMU".

Related: clint, emulator-time

## emulator-time - Time in the emulator: steps or the host clock

*what mtime counts here*

Does: decides what one tick of mtime means in the emulator. A program only ever sees time through mtime (and the time CSR), so it can't tell whether a tick took 100 ns of real time or one instruction. That leaves the emulator a choice.

How it works: two clocks, both feeding the same mtime, so the CLINT itself doesn't care:
- Step clock (the default, and the debugger's): mtime moves on a fixed amount per instruction. Deterministic: an interrupt lands on the same instruction every run, and Prev can step back over it. A ratio (ticks per instruction) can make it roughly match real seconds at the emulator's speed while staying deterministic.
- Host clock (for running xv6 interactively from rvemu): mtime follows the Mac's real time, so `sleep 10` takes 10 real seconds. Runs are no longer identical, but the command line needs no undo.
QEMU has the same idea: its -icount mode ties time to instructions, for runs that can be replayed exactly.

What the step clock changes, compared with real time:
| Situation | With one tick per instruction |
|---|---|
| Scheduling, preemption | works the same: a switch every 1,000,000 instructions instead of every 0.1 s |
| sleep 10 in xv6's shell | over as soon as enough instructions have run: at ~240 MIPS, much faster than real time |
| Debugging | interrupts on the same instruction every run; Prev undoes them |
| Idle (wfi, wait for interrupt) | no instructions run, so mtime would never reach the alarm: wfi jumps the clock forward to the next alarm (and so wastes no time spinning) |
| Waiting for a key | the hard case: with only the UART left to wait for, the emulator must wait for real input from you, not jump ahead |

Emulator: the step clock, at one tick per step: an instruction, or a trap or interrupt taken into a handler. mtime = the step clock + an offset that writing mtime changes. The step clock is not mcycle itself: they count the same steps, but a program can write mcycle, and on real hardware that doesn't move mtime. It is worked out as mcycle + an offset, and writing mcycle changes the offset by just enough that the step clock carries on as if nothing happened (the arithmetic is in csr_write, core/csr.odin). Real hardware gets this for free, since mtime is a separate clock; here there is no other clock, so without the offset `csrw mcycle, zero` would also send mtime back and push a pending alarm far into the future. For example, with mcycle = 100:
| Step | Instruction | mcycle | Step clock (mtime follows it) |
|---|---|---|---|
| 100 | ... | 100 | 100 |
| 101 | csrw mcycle, zero | 0 | 101 |
| 102 | ... | 1 | 102 |
The offset is 0 until a program writes mcycle, which is rare, or runs wfi with nothing pending: then the offset grows by however far the clock jumps to the next alarm (see wfi).

The live console (rvemu --console at a terminal; see uart) keeps time close to real for an interactive xv6 without a host clock: the emulator still runs as fast as it can, but whatever time wfi skipped is waited out in real time, at QEMU's timebase of 10 MHz (1,000,000 ticks = 0.1 s), and a key pressed during the wait ends it. An idle xv6 at the prompt then uses almost no CPU, and its clock keeps up with yours; busy work still runs faster than real time. Runs stay deterministic in steps (the wait doesn't change what the program sees), only not in wall time. From a pipe nothing is waited out.

Watch out: with the step clock, "seconds" in a program are only as real as the ratio says. Timing measured inside the emulator (how long a loop takes) tells you about instructions, not about real hardware.

Related: clint, timebase, interrupt
