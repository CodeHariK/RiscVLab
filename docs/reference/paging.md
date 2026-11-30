# Paging (Sv39): virtual memory

How supervisor and user mode see memory through page tables: what
paging is and who uses Bare mode instead, the Sv39 address and page
walk, page-table entries, satp, sfence.vma, page faults and the TLB.
Same format as instructions.md.

## paging - Virtual memory: Bare vs paging

*what paging is, and who uses it*

Does: gives each process its own addresses. With paging on, every address supervisor and user mode uses is virtual: the hart looks it up in a page table to find the physical address. The same virtual address can mean different memory in different processes, and memory a process may not touch isn't reachable at all.

How it works: satp's MODE picks one of two ways to see memory:
| | Bare (MODE 0) | Paging (MODE 8, Sv39) |
|---|---|---|
| the address in an instruction | is the address in RAM | is virtual: the page table says where it is |
| `ld a0, 0(a1)` with a1 = 0x80001000 | reads RAM at 0x80001000 | reads wherever the table maps 0x80001000 |
| protection | none: any code reaches any memory | each page says who may read, write or run it |
| cost | nothing | a page walk (3 memory reads) per access, unless a TLB remembers it |
Machine mode ignores satp: it uses physical addresses. (One exception: with mstatus.MPRV set, its loads and stores are translated as if it were in MPP's mode; see mstatus.)

Paging can't be on from reset. Page tables are data in RAM, and some code has to write them first, using physical addresses. So the hart resets with satp = 0, and a boot goes:
```
 reset: machine mode, Bare       firmware / xv6 start.c: set up, mret
 supervisor mode, Bare           xv6 main: kvminit() builds the kernel page table
 csrw satp (Sv39)                xv6 kvminithart(): paging on, never off again
 supervisor and user, paging     the kernel and every process
```
The kernel's table maps RAM and the devices at their own addresses (an identity mapping), so the instruction after `csrw satp` is still there when paging turns on.

Who uses Bare:
- machine mode, always: firmware (OpenSBI), xv6's start.c.
- a kernel's first steps, before its page table exists.
- bare-metal programs: microcontrollers (many have no paging at all), lessons 1 to 27 here, riscv-tests' `-p-` tests. (Their `-v-` tests run the same tests in user mode under a small kernel with paging on: see sv39.)

Lesson 28 is the whole story on one page: a kernel builds a three-level table, turns paging on, runs a program at virtual 0x1000, watches the hart set A and D, and maps a page on demand when the program touches an unmapped one.

For: an OS, once it runs:
- isolation: a process reaches only the pages its table maps with U, so it can't touch the kernel or other processes.
- the same addresses for every program: xv6 links every user program at 0, and each runs with its own table.
- scattered physical pages look like one block to the program.
- tricks: an unmapped guard page below the stack (an overflow faults instead of overwriting memory), memory given only when first touched, pages shared copy-on-write after fork.

Emulator: Bare and Sv39 (see satp). fetch_paging_on and data_paging_on (core/paging.odin) decide for each access: satp in Sv39 and the hart below machine mode, or, for loads and stores, machine mode with MPRV. With paging on, every fetch, load, store and atomic goes through the page walk (sv39). The Memory tab shows both addresses: "loads 8 bytes from 0x40001000 (virtual; physical 0x80001000)". The Disassembly and Source tabs list the program by physical address, so they find the pc's line through the page table and say so on top: "pc 0xffffffffffe02044 is virtual: physical 0x80002044" (or that the pc isn't mapped, when the next fetch will page-fault). The Paging tab shows the walk for the next fetch, and for the next load or store, one line per entry read: its address, its value, its flags ("V R W X U - A -") and where it points; then the physical address and which A / D bits the step will set, or the entry that says no and why ("page fault: V = 0: nothing is mapped here"). The Steps tab's detailed view gives each step's physical addresses ("mem[pc 0x2a04, physical 0x80068a04]", "store ... @ 0x4000 (physical 0x80073000)"), the A / D bits it set ("sets A and D in its page's entry at 0x80009020"), and for a page fault the entry that refused it and why. `rvemu --trace` shows the instructions at virtual pcs too. What it costs: see tlb.

Related: sv39, pte, satp, sfence.vma, Instruction_Page_Fault, tlb, mstatus, memory-map, privilege

## sv39 - The Sv39 address and the page walk

*three levels of 512 entries*

Does: Sv39 is the paging scheme xv6 uses: 39-bit virtual addresses (512 GiB), 4 KiB pages, and a page table with three levels.

How it works: a virtual address has 39 bits that matter: three 9-bit page numbers (VPN) and a 12-bit offset. Each VPN picks one of 512 entries in one level of the page table; an entry is 8 bytes, so one table fills one 4 KiB page:
```
 | VPN[2] 9 bits | VPN[1] 9 bits | VPN[0] 9 bits | offset 12 bits |
        |               |               |
 satp -> level-2 table -> level-1 table -> level-0 table -> the page, + offset
         (512 PTEs)       (512 PTEs)       (512 PTEs)
```
Bits 63..39 must all be copies of bit 38, or the address faults. So the usable addresses are the bottom 256 GiB (0 to 0x3f_ffff_ffff) and the top 256 GiB (from 0xffff_ffc0_0000_0000).

The walk, for each level from 2 down to 0:
1. read the entry (pte) at table + VPN[level] * 8; the first table is satp's PPN * 4096.
2. V = 0: page fault.
3. none of R, W, X: a pointer. The next table is at its PPN * 4096; go down a level.
4. any of R, W, X: the page itself (a leaf). Check that it allows the access, then physical address = the page + the offset.
A leaf at level 1 maps 2 MiB at once, at level 2 1 GiB (a "superpage"): the lower VPNs then count as part of the offset, and the leaf's PPN must be a multiple of that size.

### Worked example

The kernel (supervisor mode) loads from virtual address 0x40203234:
```
 0x40203234 = ...0 000000001 000000001 000000011 001000110100
                   VPN[2]=1  VPN[1]=1  VPN[0]=3  offset=0x234
```
The kernel has set up three tables and the page in RAM: the root at 0x80010000 (satp's PPN = 0x80010), level 1 at 0x80011000, level 0 at 0x80012000, the page at 0x80050000. The walk reads one entry per level, at table + VPN * 8:
| Level | Entry at | Holds | Meaning |
|---|---|---|---|
| 2 | 0x80010008 | 0x20004401 | V only (no R W X): the next table, at 0x80011 * 4096 = 0x80011000 |
| 1 | 0x80011008 | 0x20004801 | V only: the next table, at 0x80012000 |
| 0 | 0x80012018 | 0x20014007 | V R W: the page, at 0x80050000 |
Physical address = the page + the offset = 0x80050234.

From user mode the same load faults: that last entry has no U, so the page is the kernel's. With U (0x20014017) it works the same.

For: why three levels: one flat table for all 2^27 pages would take 1 GiB per process. With levels, a table exists only for the parts of the address space in use, so a small process needs just 3 tables (12 KiB).

Emulator: translate (core/paging.odin) does the walk. It only reads the tables; a table outside RAM is an access fault. The debugger's Paging tab uses translate_traced, the same walk built a second time with tracing on (a compile-time switch, so the hart's copy has none of it): each entry read, and why it stopped (Walk_Fault). Tests: unit_tests/paging_test.odin (the worked example, each fault, superpages, and small programs run in user mode), and riscv-tests: dirty, icache-alias, and the 87 `-v` tests, which run in user mode under a small kernel (env/v/vm.c) that maps every page on first touch and checks A and D at the end.

Related: paging, pte, satp, Instruction_Page_Fault

## pte - Page-table entry

*8 bytes: a page number and flags*

Does: one entry of a page table: either points to the next level's table, or maps a page and says what may be done with it.

How it works:
```
  bit:  63..54 | 53..10 | 9..8 | 7 | 6 | 5 | 4 | 3 | 2 | 1 | 0
        (0)    |  PPN   | RSW  | D | A | G | U | X | W | R | V
```
- V (bit 0): valid. 0 means nothing is mapped; the other bits are then free for the OS.
- R, W, X (bits 1..3): the page may be read, written, executed. All three 0: the entry points to the next table.
- U (bit 4): user mode may use the page. Supervisor mode may read and write it only with mstatus.SUM, and never fetch from it.
- G (bit 5): global: the mapping is the same in every address space (kernel pages), so a TLB keeps it across satp switches.
- A (bit 6): accessed: the page was read, written or fetched since software last cleared A.
- D (bit 7): dirty: the page was written since software last cleared D.
- RSW (bits 9..8): for the OS's own use; the hardware ignores them.
- PPN (bits 53..10): the physical page number: the page, or the next table, is at PPN * 4096, `(pte >> 10) << 12`.
- bits 63..54: reserved, must be 0.

What R, W and X mean together:
| X W R | Meaning |
|---|---|
| 0 0 0 | a pointer to the next level |
| 0 0 1 | read-only |
| 0 1 0 | reserved: a page fault |
| 0 1 1 | read and write |
| 1 0 0 | execute only (loads too, with mstatus.MXR) |
| 1 0 1 | read and execute |
| 1 1 0 | reserved: a page fault |
| 1 1 1 | read, write and execute |

For: xv6 maps kernel code R X, kernel data R W, and user pages with U (PTE_V, PTE_R, ... in kernel/riscv.h). The OS reads A and D to pick pages to evict and to know which need writing back to disk.

Emulator: PTE_V ... PTE_D (core/paging.odin). Who sets A and D: the spec lets a hart either page-fault when one needs setting, so the kernel sets it, or set it itself. This hart sets them, as QEMU does, and xv6 needs that: its mappages writes entries without A or D, and nothing sets them later. After a walk that didn't fault, the step's access marks the leaf entry (pte_mark): A for every access, A and D for a store (SC and the AMOs count as stores, LR as a load). Pointer entries are never marked. One step can mark two entries, the fetch's and the data access's; undo puts both back, even when they are the same entry. The debugger's peeks walk the table without marking anything. If an instruction faults and there's no handler, the machine stops, and an A the fetch set stays set, as on real hardware.

Related: sv39, paging, Instruction_Page_Fault, mstatus

## satp - Supervisor address translation and protection

*CSR 0x180, supervisor, read / write*

Does: says which page table translates the addresses supervisor and user mode use, and how (the mode). With MODE = 0 (Bare) addresses are used as they are; with MODE = 8 (Sv39) every address supervisor and user mode use goes through the page table.

Fields:
```
  bit:   63 .. 60 | 59 .. 44 | 43 .. 0
  field:   MODE   |   ASID   |   PPN
```
- MODE: 0 Bare (no translation), 8 Sv39 (three-level page tables, the mode xv6 uses).
- ASID: an address-space number, so the hardware can keep several programs' translations at once.
- PPN: the physical page number of the top-level page table (its address / 4096).

How it works: writing a mode the hart doesn't have is ignored whole (WARL). Software uses that to probe: write Sv39, read back; still 0 means no paging.

For: the kernel switches page tables by writing satp, e.g. on every switch to another process.

Emulator: Bare and Sv39 (core/csr.odin): a write with MODE = 0 or 8 is kept, any other is ignored. ASID is stored but not used: writing satp empties the TLB (see tlb), so entries never need tagging with it. With Sv39, every fetch, load, store and atomic in supervisor or user mode is translated (core/paging.odin); machine mode uses physical addresses, except for its loads and stores with mstatus.MPRV. The CSRs tab shows the mode and the root table: "Sv39, root table at 0x80002000".

Related: paging, sv39, sfence.vma, tlb, csr-addresses, privilege

Example:
```
li    t0, 8
slli  t0, t0, 60          # MODE = Sv39
csrw  satp, t0
csrr  t1, satp            # 0 here: Sv39 isn't there yet
```

## sfence.vma - Flush address translations

*R-type, privileged*

Does: tells the hart the page tables have changed, so any translations it remembers must be forgotten. `sfence.vma` alone forgets all of them; `sfence.vma rs1, rs2` only those for the virtual address in rs1 and the address space (ASID) in rs2, where zero (the register x0) means all.

How it works: a hart keeps recent translations in a TLB (translation lookaside buffer) so it doesn't walk the page table on every access. The TLB isn't kept in step with the page tables in memory: after changing an entry, or writing satp, the kernel must run `sfence.vma`, or the hart may keep using the old translation.
```
 funct7    rs2    rs1    funct3  rd      opcode
 0001001   asid   addr   000     00000   1110011 (SYSTEM)
```

For: every page-table change in a kernel: xv6 runs it right after writing satp, and after unmapping pages.

Emulator: empties the whole TLB (see tlb), whatever rs1 and rs2 name: forgetting more than asked is always allowed. User mode may not run it, and supervisor mode may not while mstatus.TVM is set (Illegal_Instruction).

Watch out: forgetting it is a classic kernel bug: the old translation is used until the entry happens to be pushed out. Here that is soon (64 entries per kind of access), on real hardware maybe much later.

Related: tlb, satp, paging, mstatus, encodings#Fences and system

## Instruction_Page_Fault Load_Page_Fault Store_Page_Fault - Page faults (causes 0xc, 0xd, 0xf)

*exception: a fault*

Does: raised when paging is on and the page table has no valid entry for a virtual address, or the entry forbids the access: a fetch from a page without X, a load without R, a store without W, user mode touching a page without U, supervisor mode touching a user page without SUM. 0xc is a fetch, 0xd a load, 0xf a store or atomic.

How it works: mepc (or sepc) = the instruction, mtval (or stval) = the virtual address that faulted, so the handler knows which page. The handler can map the page and return to the same instruction, which then runs again and succeeds.

What makes the walk fault:
| Problem | Example |
|---|---|
| an entry has V = 0 | nothing mapped there |
| the page forbids the access | a store without W, a fetch without X, a load without R (or X with MXR) |
| user mode and no U | a process reading kernel memory |
| supervisor mode, a U page, SUM = 0 (or any fetch) | the kernel touching user memory without saying so |
| bits 63..39 aren't copies of bit 38 | outside the 39-bit space |
| a superpage whose page number isn't aligned to its size | misaligned 2 MiB or 1 GiB page |
| W without R, reserved bits set, a pointer at level 0 | a broken entry |

For: virtual memory: catching bad pointers in a process, and loading pages only when touched (xv6 uses it for copy-on-write and lazy allocation in its labs). medeleg usually sends them to the kernel.

Emulator: the page walk raises them (translate, core/paging.odin), and medeleg can delegate them. A page table that sits outside RAM gives an access fault instead (Instruction_Access_Fault, Load_Access_Fault, Store_Access_Fault), as the spec says. An access that crosses into the next page traps as misaligned rather than being split, which the spec allows.

Related: sv39, pte, paging, medeleg, mtval, trap

## tlb - The TLB, and what paging costs

*remembering translations*

Does: a TLB (translation lookaside buffer) is a small cache in the hart of recent translations: virtual page -> physical page and its flags. With it, most accesses skip the page walk.

How it works: without a TLB, every access with paging on first walks the table: 3 memory reads (one per level) before the real access, so a load takes 4 reads, and so does fetching each instruction. Programs keep touching the same few pages, so even 32 to 64 entries hit nearly every time; a miss walks the table and keeps the result.

The TLB isn't kept in step with memory: changing an entry in RAM doesn't change the TLB's copy, which is why sfence.vma exists. The ASID in satp tags each entry, so one TLB can hold several processes' translations and switching satp doesn't have to forget them all; G pages belong to every address space.

For: speed. Real cores have one, often two levels, with separate ones for fetches and for data.

Emulator: three direct-mapped tables of 64 entries (core/tlb.odin), one each for fetches, loads and stores. An entry is virtual page -> physical page, tagged with the privilege the access was checked at (user and supervisor mode never share entries; machine mode with MPRV uses MPP's). A walk that allows an access, and has set A (and D for a store), adds an entry; the page's low 6 page-number bits pick the slot, and a newer page with the same bits takes it over. So a hit needs no permission check and no A / D update: a load entry is a readable page, a store entry a writable, dirty one, and a store to a page known only for loads misses and walks to set D. Large pages are kept 4 KiB at a time. The whole TLB is emptied by sfence.vma (whatever rs1 and rs2 say), any satp write, a write to mstatus / sstatus that changes SUM or MXR, stepping back (so a step done again walks and sets A / D again, as the first time), and a store from the front end (a test or the debugger writing memory). ASIDs and G pages aren't used: emptying it on every satp write makes them unnecessary. The debugger's Paging tab and step details still show a full walk: they peek at the page table, they don't use the TLB.

What paging costs here:
| Case | Cost |
|---|---|
| Bare mode (the lessons, riscv-tests), 500M-step loops | about 7% slower than before paging: about 3% for the fetch_paging_on check on every step, the rest because cpu_step holds a call to fetch_address_paged, even though it never runs. The TLB changed nothing here |
| paging on: xv6 to the shell prompt (600M steps) | 7.9 s without the TLB, 5.6 s with it (the first 550M steps or so are kinit filling RAM with paging still off) |
| paging on: xv6, 3 billion steps | 66 s without the TLB, 37.5 s with it; the page walk went from half the time to none, and the TLB lookups take about a sixth |

Watch out: a missing sfence.vma after changing a page table means old translations keep being used, here as on real hardware.

Related: sfence.vma, sv39, pte, satp, paging
