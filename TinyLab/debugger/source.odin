package tinydbg

import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

// The program's source, for the Source tab: its source file's lines, and
// which line each instruction came from. Read from the .lines file the
// build writes next to the ELF (tests/elf_lines.sh):
//
//   source /path/to/TinyLab/tests/t3c_iret.s
//   80000000 19          <- instruction address (hex), source line
//   80000008 20
//
// A line that makes several instructions is listed at its first; the
// ones after it belong to the closest entry before them. The assembler
// lists only instructions: a `.word` in the code (t3c_iret's illegal
// instruction) gets no entry, so source_load adds those itself
// (add_word_entries). One source file
// for now (the tests); the format allows more, for TinyOS's C later.
// A program without a .lines file has no source: the tab says so.

Line_Entry :: struct {
	address: u32,
	line:    int,
}

Source :: struct {
	path:    string, // the source file
	text:    []u8, // its contents, which `lines` point into
	lines:   []string, // line 1 is lines[0]
	entries: [dynamic]Line_Entry, // sorted by address
}

// Loads the source for the program at `elf_path`; ok is false if there
// is no .lines file or its source can't be read.
source_load :: proc(elf_path: string) -> (source: Source, ok: bool) {
	map_path := strings.concatenate({strings.trim_suffix(elf_path, ".elf"), ".lines"}, context.temp_allocator)
	map_text, map_error := os.read_entire_file(map_path, context.temp_allocator)
	if map_error != nil {
		return {}, false
	}
	for row in strings.split_lines(string(map_text), context.temp_allocator) {
		if strings.has_prefix(row, "source ") {
			if source.path == "" {
				source.path = strings.clone(row[len("source "):])
			}
			continue
		}
		fields := strings.fields(row, context.temp_allocator)
		if len(fields) != 2 {
			continue
		}
		address, address_ok := strconv.parse_u64_of_base(fields[0], 16)
		line, line_ok := strconv.parse_int(fields[1])
		if address_ok && line_ok {
			append(&source.entries, Line_Entry{u32(address), line})
		}
	}
	text, text_error := os.read_entire_file(source.path, context.allocator)
	if source.path == "" || text_error != nil {
		source_free(&source)
		return {}, false
	}
	source.text = text
	source.lines = strings.split_lines(string(text))
	by_address :: proc(a, b: Line_Entry) -> bool { return a.address < b.address }
	slice.sort_by(source.entries[:], by_address)
	add_word_entries(&source)
	slice.sort_by(source.entries[:], by_address)
	return source, true
}

// Entries for `.word` lines in the code. Between two entries, the
// `.word`s just before the second one fill the 4-byte slots just before
// its address (counting back from it: the line before them may make
// several instructions, so its end isn't known).
//
//   80000028 28      mv    s3, a0
//                    .word 0         <- 80000028 + ? ... = 80000030 - 4
//                                       (a label in front, bad: .word 0,
//                                       is skipped)
//   80000030 30      csrr  s4, sstatus
@(private = "file")
add_word_entries :: proc(source: ^Source) {
	count := len(source.entries)
	for i in 1 ..< count {
		before, after := source.entries[i - 1], source.entries[i]
		address := after.address
		for line := after.line - 1; line > before.line && line <= len(source.lines); line -= 1 {
			code := source.lines[line - 1]
			if hash := strings.index_byte(code, '#'); hash >= 0 {
				code = code[:hash]
			}
			code = without_labels(strings.trim_space(code))
			if code == "" {
				continue // a blank or comment line, or only a label
			}
			if !strings.has_prefix(code, ".word") || address - 4 <= before.address {
				break
			}
			address -= 4
			append(&source.entries, Line_Entry{address, line})
		}
	}
}

source_free :: proc(source: ^Source) {
	delete(source.path)
	delete(source.text)
	delete(source.lines)
	delete(source.entries)
	source^ = {}
}

// The source line `address` came from: the closest entry at or before
// it. ok is false before the first entry or outside the code.
source_line_at :: proc(source: ^Source, address: u32, code_end: u32) -> (line: int, ok: bool) {
	entries := source.entries[:]
	if len(entries) == 0 || address < entries[0].address || address >= code_end {
		return 0, false
	}
	// The first entry after `address`; the one before it is the line.
	after, _ := slice.binary_search_by(entries, address, proc(entry: Line_Entry, address: u32) -> slice.Ordering {
		return .Less if entry.address <= address else .Greater
	})
	return entries[after - 1].line, true
}

// The line without the labels in front of it: "bad:    .word 0" is
// ".word 0". A label is a name and a colon.
@(private = "file")
without_labels :: proc(code: string) -> string {
	code := code
	for {
		colon := strings.index_byte(code, ':')
		if colon <= 0 || !is_label_name(code[:colon]) {
			return code
		}
		code = strings.trim_space(code[colon + 1:])
	}
}

@(private = "file")
is_label_name :: proc(name: string) -> bool {
	for c in transmute([]u8)name {
		letter := c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '_' || c == '.' || c == '$'
		if !letter && !(c >= '0' && c <= '9') {
			return false
		}
	}
	return true
}
