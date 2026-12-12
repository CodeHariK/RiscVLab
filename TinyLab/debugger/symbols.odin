package tinydbg

import "core:fmt"
import "core:slice"
import "core:strings"
import m "../machine"

// The program's names for its addresses: its functions and labels
// (square, main, handler, loop), from the ELF file's symbol table, for
// the Disassembly tab (a name above the address it starts, and after a
// jump's target: jal ra,80000008 <square>) and the Stack tab.
//
// The symbol table is a section the loader doesn't need (only the
// segments are loaded): the section headers say where it is, and the
// names are in the string table it links to. Each entry, 16 bytes:
//
//   +0 name   offset of the name in the string table
//   +4 value  the address
//   +8 size   (unused here)
//   +12 info  low 4 bits: the type (0 none: an assembly label, 1 data,
//             2 function, 3 section, 4 file)
//   +14 shndx the section it is in; 0: not defined in this file
//
// Kept: names of things defined in the program, not sections or files,
// nor RISC-V's mapping symbols ($x, $d) or the assembler's local labels
// (.L...).

Symbol :: struct {
	address: u32,
	name:    string, // points into the session's file
}

SHT_SYMTAB :: 2

// The symbols in `file` (an ELF file the loader accepted), sorted by
// address; none if it has no symbol table.
symbols_load :: proc(file: []u8) -> [dynamic]Symbol {
	symbols: [dynamic]Symbol
	shoff := m.read_u32(file, 32) // where the section headers are
	shentsize := m.read_u16(file, 46)
	shnum := m.read_u16(file, 48)
	if shoff == 0 || u64(shoff) + u64(shnum) * u64(shentsize) > u64(len(file)) {
		return symbols
	}
	for i in 0 ..< shnum {
		header := shoff + i * shentsize
		if m.read_u32(file, header + 4) != SHT_SYMTAB {
			continue
		}
		table := m.read_u32(file, header + 16) // sh_offset
		size := m.read_u32(file, header + 20) // sh_size
		strings_header := shoff + m.read_u32(file, header + 24) * shentsize // sh_link: its string table
		names := m.read_u32(file, strings_header + 16)
		names_size := m.read_u32(file, strings_header + 20)
		if u64(table) + u64(size) > u64(len(file)) || u64(names) + u64(names_size) > u64(len(file)) {
			return symbols
		}
		for entry := table; entry + 16 <= table + size; entry += 16 {
			name := symbol_name(file[names:names + names_size], m.read_u32(file, entry))
			kind := file[entry + 12] & 0xf
			defined := m.read_u16(file, entry + 14) != 0
			if !defined || kind > 2 || name == "" || name[0] == '$' || strings.has_prefix(name, ".L") {
				continue
			}
			append(&symbols, Symbol{m.read_u32(file, entry + 4), name})
		}
	}
	slice.sort_by(symbols[:], proc(a, b: Symbol) -> bool { return a.address < b.address })
	return symbols
}

// The 0-ended name at `offset` in the string table.
@(private = "file")
symbol_name :: proc(table: []u8, offset: u32) -> string {
	if offset >= u32(len(table)) {
		return ""
	}
	end := offset
	for end < u32(len(table)) && table[end] != 0 {
		end += 1
	}
	return string(table[offset:end])
}

// The names that start at `address` ("" if none), joined: an address
// can have two (a label right at a function's start).
symbols_at :: proc(symbols: []Symbol, address: u32) -> string {
	names := make([dynamic]string, context.temp_allocator)
	for symbol in symbols {
		if symbol.address == address {
			append(&names, symbol.name)
		}
	}
	return strings.join(names[:], ", ", context.temp_allocator)
}

// "<square>" or "<print+0x18>": the closest name at or before
// `address`, as objdump writes a jump's target; "" before the first.
symbol_offset_text :: proc(symbols: []Symbol, address: u32) -> string {
	best := -1
	for symbol, i in symbols {
		if symbol.address > address {
			break
		}
		best = i
	}
	if best < 0 {
		return ""
	}
	symbol := symbols[best]
	if symbol.address == address {
		return fmt.tprintf("<%s>", symbol.name)
	}
	return fmt.tprintf("<%s+0x%x>", symbol.name, address - symbol.address)
}
