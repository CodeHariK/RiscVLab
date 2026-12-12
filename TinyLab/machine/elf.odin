package machine

// Loading a program: a 32-bit little-endian RISC-V ELF file, as gcc and
// ld make it. Only what running it needs: check the header, copy each
// loadable segment to its address in RAM (zeroing the part that isn't in
// the file: .bss), and return where it starts.
//
// The ELF header (the first 52 bytes) and its fields used here:
//   0  e_ident: 0x7f 'E' 'L' 'F', class (1: 32-bit), data (1: little-endian)
//  18  e_machine (243: RISC-V)        24  e_entry: the first instruction
//  28  e_phoff: where the program headers start
//  36  e_flags (bit 0: uses compressed instructions)
//  42  e_phentsize, 44 e_phnum: each program header's size, how many
//
// A program header (32 bytes): what to load where.
//   0  p_type (1: PT_LOAD)   4  p_offset: where its bytes are in the file
//   8  p_vaddr: its address  16 p_filesz: bytes in the file
//  20  p_memsz: bytes in memory (the rest are zeros)

PT_LOAD :: 1
PF_X :: 1 // p_flags: the segment holds code

// Where the program's code is: its executable segments, from the lowest
// address to the end of the highest (for --disasm and the debugger).
code_start, code_end: u32
EM_RISCV :: 243
EF_RISCV_RVC :: 1

// The 16 or 32-bit little-endian number at `offset` in `data`; 0 past
// its end (the checks below then fail).
read_u16 :: proc(data: []u8, offset: u32) -> u32 {
	if u64(offset) + 2 > u64(len(data)) {
		return 0
	}
	return u32(data[offset]) | u32(data[offset + 1]) << 8
}

read_u32 :: proc(data: []u8, offset: u32) -> u32 {
	return read_u16(data, offset) | read_u16(data, offset + 2) << 16
}

// Loads `file` into RAM. Returns its entry point, or a reason it can't
// run here (error is "" when it loaded).
elf_load :: proc(file: []u8) -> (entry: u32, error: string) {
	// 1. Is it an ELF file? Every one starts with the same 4 bytes, the
	//    "magic number": 0x7f, then the letters E, L, F. 52 bytes is the
	//    size of a 32-bit ELF header, so a shorter file can't be one.
	if len(file) < 52 || file[0] != 0x7f || file[1] != 'E' || file[2] != 'L' || file[3] != 'F' {
		return 0, "not an ELF file"
	}
	// 2. Is it the right kind? Byte 4 is the class (1: 32-bit, 2: 64-bit)
	//    and byte 5 the byte order (1: little-endian). The rest of the
	//    header is only readable once these are known: they say how big
	//    each field is and which byte comes first.
	if file[4] != 1 || file[5] != 1 {
		return 0, "not a 32-bit little-endian ELF file"
	}
	// 3. Is it for this CPU? e_machine says which instruction set the
	//    code is in; an x86 or ARM program would be nonsense here.
	if read_u16(file, 18) != EM_RISCV {
		return 0, "not a RISC-V program"
	}
	// 4. Did the compiler use compressed (2-byte) instructions? The linker
	//    sets this flag when any code does; this machine has only 4-byte
	//    instructions, so such a program would stop at its first one.
	if read_u32(file, 36) & EF_RISCV_RVC != 0 {
		return 0, "built with compressed instructions (use -march=rv32im_zicsr)"
	}

	// 5. The program headers: a table of e_phnum entries, each e_phentsize
	//    bytes, starting e_phoff bytes into the file. Each entry describes
	//    a segment: a run of bytes to put somewhere in memory.
	code_start, code_end = 0xffff_ffff, 0
	phoff := read_u32(file, 28)
	phentsize := read_u16(file, 42)
	phnum := read_u16(file, 44)
	for i in 0 ..< phnum {
		ph := phoff + i * phentsize // where entry i starts in the file

		// Only PT_LOAD segments go into memory; the others are notes for
		// tools (here: RISC-V attributes, which say what the code needs).
		if read_u32(file, ph) != PT_LOAD {
			continue
		}
		offset := read_u32(file, ph + 4) // where its bytes are in the file
		vaddr := read_u32(file, ph + 8) // the address they go to
		filesz := read_u32(file, ph + 16) // how many bytes the file holds
		memsz := read_u32(file, ph + 20) // how many it takes in memory
		flags := read_u32(file, ph + 24) // 1: code (X), 2: writable, 4: readable
		if memsz == 0 {
			continue // an empty segment (a program with no data): nothing to load
		}

		// A broken file could claim bytes past its own end, or fewer bytes
		// in memory than in the file: refuse it rather than copy garbage.
		if u64(offset) + u64(filesz) > u64(len(file)) || filesz > memsz {
			return 0, "a segment is cut short"
		}
		// The whole segment must land in RAM: paging is off when a program
		// starts, so its addresses are physical ones.
		if !in_ram(vaddr, memsz) {
			return 0, "a segment isn't in RAM (link it at 0x80000000)"
		}

		// 6. Copy the segment's bytes to their address. ram[0] is RAM_BASE,
		//    so the address minus RAM_BASE is the index into the array.
		start := vaddr - RAM_BASE
		copy(ram[start:start + filesz], file[offset:offset + filesz])
		if flags & PF_X != 0 {
			code_start = min(code_start, vaddr)
			code_end = max(code_end, vaddr + filesz)
		}
		// The memsz - filesz bytes after them are .bss: variables that
		// start at zero, so the file doesn't store them. RAM is still all
		// zeros (nothing ran yet), so there is nothing to clear.
	}

	// 7. e_entry: the address of the first instruction (the `_start`
	//    label, by the linker script's ENTRY). The CPU starts there.
	return read_u32(file, 24), ""
}
