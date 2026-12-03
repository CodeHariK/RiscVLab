package kernel

// The ELF executable format, as much as exec needs: xv6's kernel/elf.h.

ELF_MAGIC :: 0x464C457F // "\x7fELF", little-endian

// The file header.
Elfhdr :: struct {
	magic:     u32, // ELF_MAGIC
	elf:       [12]u8,
	type:      u16,
	machine:   u16,
	version:   u32,
	entry:     u64, // where the program starts
	phoff:     u64, // the program headers' offset in the file
	shoff:     u64,
	flags:     u32,
	ehsize:    u16,
	phentsize: u16,
	phnum:     u16, // how many program headers
	shentsize: u16,
	shnum:     u16,
	shstrndx:  u16,
}
#assert(size_of(Elfhdr) == 64)

// A program header: a segment to load.
Proghdr :: struct {
	type:   u32, // ELF_PROG_LOAD: load it
	flags:  u32, // ELF_PROG_FLAG_*
	off:    u64, // its bytes' offset in the file
	vaddr:  u64, // where it goes in memory
	paddr:  u64,
	filesz: u64, // bytes in the file
	memsz:  u64, // bytes in memory (the rest zeroed: bss)
	align:  u64,
}
#assert(size_of(Proghdr) == 56)

ELF_PROG_LOAD :: 1

ELF_PROG_FLAG_EXEC :: 1
ELF_PROG_FLAG_WRITE :: 2
ELF_PROG_FLAG_READ :: 4
