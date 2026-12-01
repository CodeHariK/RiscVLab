package state

import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

// The program's source, for the Source view: the text of its source files
// and which line of which file each instruction came from.
//
// The build writes a `.lines` file next to each program (see
// tests/programs/Makefile; tests/xv6/build.sh for xv6's kernel):
//
//   source /path/to/program.s
//   80000000 16          <- instruction address (hex), source line
//   80000004 17
//
// A lesson has one source file. A C program has many: each "source" line
// starts the entries of a file (xv6's kernel: kernel/proc.c, and
// kernel/riscv.h for its inlined helpers, the same file named again each
// time the compiler comes back to it).
//
// A line that produces several instructions (e.g. `li` with a big value)
// is listed once, at its first instruction; later instructions belong to
// the closest entry before them.
//
// The assembler only lists instructions: a data directive in the code
// (`.word 0xffffffff`, an instruction that doesn't exist, in lesson 14)
// gets no entry, so its address would show as part of the line before.
// source_load adds those entries itself (add_data_entries).
//
// Programs without one (raw binaries, files built elsewhere) simply have
// no Source view.

Line_Entry :: struct {
	address: u64,
	line:    int,
	file:    int, // index into Source_Map.files
}

Source_File :: struct {
	path:  string,
	lines: []string, // the text, one entry per line (line 1 = lines[0])
	text:  []u8, // backing storage the lines point into
}

Source_Map :: struct {
	files:   [dynamic]Source_File,
	entries: [dynamic]Line_Entry, // sorted by address (source_line_at searches them)
	// The first file's lines: a lesson's .s file, whose header the
	// debugger reads (lesson_header, the Docs line).
	lines:   []string,
	// Backing storage the paths point into.
	map_text: []u8,
}

// Loads the source map for the program at `program_path`. ok = false if
// there is no `.lines` file or its source can't be read.
source_load :: proc(program_path: string) -> (source: Source_Map, ok: bool) {
	map_text, map_error := os.read_entire_file(lines_file_path(program_path), context.allocator)
	if map_error != nil {
		return {}, false
	}
	source.map_text = map_text

	// Each file once, whichever "source" line names it; -1 for one that
	// can't be read: its entries are left out.
	file_index: map[string]int
	defer delete(file_index)
	file := -1
	for line in strings.split_lines(string(map_text), context.temp_allocator) {
		if strings.has_prefix(line, "source ") {
			path := strings.trim_prefix(line, "source ")
			index, known := file_index[path]
			if !known {
				index = source_file_load(&source, path)
				file_index[path] = index
			}
			file = index
			continue
		}
		if file < 0 {
			continue
		}
		fields := strings.fields(line, context.temp_allocator)
		if len(fields) != 2 {
			continue
		}
		address, address_ok := strconv.parse_u64_of_base(fields[0], 16)
		line_number, line_ok := strconv.parse_int(fields[1])
		if address_ok && line_ok {
			append(&source.entries, Line_Entry{address, line_number, file})
		}
	}
	if len(source.files) == 0 || len(source.entries) == 0 {
		source_destroy(&source)
		return {}, false
	}

	// The build writes them in address order, but a program with several
	// code sections might not: the lookup needs them sorted. (A stable
	// sort keeps the first line listed for an address first.)
	slice.stable_sort_by(source.entries[:], proc(a, b: Line_Entry) -> bool {
		return a.address < b.address
	})

	source.lines = source.files[0].lines
	if len(source.files) == 1 && strings.has_suffix(source.files[0].path, ".s") {
		add_data_entries(&source)
	}
	return source, true
}

// Reads one source file into source.files; its index, or -1 if it can't
// be read.
@(private = "file")
source_file_load :: proc(source: ^Source_Map, path: string) -> int {
	text, error := os.read_entire_file(path, context.allocator)
	if error != nil {
		return -1
	}
	make_printable(text)
	append(&source.files, Source_File{path = path, lines = strings.split_lines(string(text)), text = text})
	return len(source.files) - 1
}

// Adds entries for the data directives between two listed lines. Their
// bytes sit at the end of the gap between the two entries' addresses,
// just before the next entry: the line before may have used the start of
// it for more instructions (a pseudo-instruction).
//
//   80000010 20   li   s1, 0             4 bytes: 0x10
//   (none)   21   .word 0xffffffff       4 bytes: 0x14 = 0x18 - 4
//   80000018 22   li   t1, 0x1000
@(private = "file")
add_data_entries :: proc(source: ^Source_Map) {
	listed := len(source.entries)
	for index in 0 ..< listed - 1 {
		this, next := source.entries[index], source.entries[index + 1]
		if next.line <= this.line + 1 {
			continue // nothing between them (or out of order)
		}
		total: u64
		for line in this.line + 1 ..< next.line {
			total += data_directive_size(source_text(source, 0, line))
		}
		if total == 0 || total >= next.address - this.address {
			continue // no data, or it doesn't fit after the line before
		}
		address := next.address - total
		for line in this.line + 1 ..< next.line {
			size := data_directive_size(source_text(source, 0, line))
			if size > 0 {
				append(&source.entries, Line_Entry{address, line, 0})
				address += size
			}
		}
	}
	if len(source.entries) > listed {
		slice.stable_sort_by(source.entries[:], proc(a, b: Line_Entry) -> bool {
			return a.address < b.address
		})
	}
}

// The text of line `line` (counted from 1) of file `file`, or "".
source_text :: proc(source: ^Source_Map, file: int, line: int) -> string {
	if file < 0 || file >= len(source.files) {
		return ""
	}
	lines := source.files[file].lines
	if line < 1 || line > len(lines) {
		return ""
	}
	return lines[line - 1]
}

// The source file's path as the Source view names it: from its last
// two folders on ("kernel/proc.c").
source_file_name :: proc(source: ^Source_Map, file: int) -> string {
	if file < 0 || file >= len(source.files) {
		return ""
	}
	path := source.files[file].path
	cut := len(path)
	for _ in 0 ..< 2 {
		slash := strings.last_index_byte(path[:cut], '/')
		if slash < 0 {
			return path
		}
		cut = slash
	}
	return path[cut + 1:]
}

// C (or a header) or Odin: comments start with "//"; assembly: with
// "#" (which in C starts #include, in Odin #force_inline).
source_is_c :: proc(source: ^Source_Map, file: int) -> bool {
	if file < 0 || file >= len(source.files) {
		return false
	}
	path := source.files[file].path
	return strings.has_suffix(path, ".c") || strings.has_suffix(path, ".h") || strings.has_suffix(path, ".odin")
}

// How many bytes a data directive line puts in memory: the size of one
// value times how many values it lists (`.word 1, 2` is 8). 0 for any
// other line: an instruction, a label alone, a comment, other directives.
@(private = "file")
data_directive_size :: proc(text: string) -> u64 {
	line := text
	if comment := strings.index_byte(line, '#'); comment >= 0 {
		line = line[:comment]
	}
	line = strings.trim_space(line)
	if colon := strings.index_byte(line, ':'); colon >= 0 {
		line = strings.trim_space(line[colon + 1:]) // after a label: "bad: .word 0"
	}
	directive, _, values := strings.partition(line, " ")
	size: u64
	switch directive {
	case ".byte":
		size = 1
	case ".half", ".2byte", ".short":
		size = 2
	case ".word", ".4byte", ".long":
		size = 4
	case ".dword", ".8byte", ".quad":
		size = 8
	case:
		return 0
	}
	if strings.trim_space(values) == "" {
		return 0
	}
	return size * u64(strings.count(values, ",") + 1)
}

source_destroy :: proc(source: ^Source_Map) {
	for file in source.files {
		delete(file.lines)
		delete(file.text)
	}
	delete(source.files)
	delete(source.entries)
	delete(source.map_text)
	source^ = {}
}

// The source file and line of the instruction at `address`: the entry
// with the highest address not above it (binary search). ok = false
// before the first entry.
source_line_at :: proc(source: ^Source_Map, address: u64) -> (file: int, line: int, ok: bool) {
	low, high := 0, len(source.entries)
	for low < high {
		middle := (low + high) / 2
		if source.entries[middle].address <= address {
			low = middle + 1
		} else {
			high = middle
		}
	}
	if low == 0 {
		return 0, 0, false
	}
	entry := source.entries[low - 1]
	return entry.file, entry.line, true
}

// The font only has printable ASCII glyphs, so tabs and carriage returns
// become spaces and any other non-printable byte becomes '?'.
@(private = "file")
make_printable :: proc(text: []u8) {
	for &character in text {
		switch character {
		case '\n', ' ' ..= '~':
		case '\t', '\r':
			character = ' '
		case:
			character = '?'
		}
	}
}

// program.elf -> program.lines; a file without .elf gets .lines appended.
@(private = "file")
lines_file_path :: proc(program_path: string) -> string {
	stem := strings.trim_suffix(program_path, ".elf")
	return strings.concatenate({stem, ".lines"}, context.temp_allocator)
}
