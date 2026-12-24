package tinydbg

import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

// The Programs window's list: the test programs, tests/*.s and the C
// ones, tests/*.c, that have been built (build/tests/*.elf, by make check). Found next to tinydbg
// itself (build/tinydbg): ../tests for the sources, tests/ for the ELFs.
//
// What each one is about comes from the comment at the top of its source,
// up to the first "# expect:" or "# args:" line ("//" in C); its UART
// input from an
// "# args: --input TEXT" line (as tests/check.sh gives it to tinyemu):
//
//   # T4c: the interrupt controller and UART input: ...   description
//   # expect: ...
//   # args: --input tinylab                                input

Program :: struct {
	name:        string, // the file's name without .s: t4c_echo
	step:        string, // the plan's step it tests: "t4" (from the name)
	description: string,
	path:        string, // the ELF
	input:       string, // the UART's typed input
	disk:        string, // the disk image (absolute), or ""
}

// What each step's tests are about (README: Plan), for the list's
// headings.
step_title :: proc(step: string) -> string {
	switch step {
	case "t2": return "T2: the CPU, memory and UART output"
	case "t3": return "T3: CSRs and traps"
	case "t4": return "T4: interrupts, the timer and UART input"
	case "t5": return "T5: paging"
	case "t6": return "T6: the disk"
	case "k0": return "K0: C on the bare machine (no OS yet)"
	}
	return step
}

programs: [dynamic]Program

programs_load :: proc() {
	// Where tinydbg itself is: from the system (right however it was
	// started: a symlink, the PATH), else from how it was called.
	here, error := os.get_executable_directory(context.temp_allocator)
	if error != nil {
		here = absolute(filepath.dir(os.args[0]))
	}
	sources := join({here, "..", "tests"}, context.temp_allocator)
	builds := join({here, "tests"}, context.temp_allocator)
	for name in sorted_sources(sources) {
		stem := name[:strings.last_index_byte(name, '.')]
		elf := join({builds, strings.concatenate({stem, ".elf"}, context.temp_allocator)})
		if !os.exists(elf) {
			delete(elf)
			continue // not built yet
		}
		program := read_header(join({sources, name}, context.temp_allocator))
		program.name = strings.clone(stem)
		program.description = without_step(program.description, program.name)
		program.step = program.name[:min(2, len(program.name))]
		program.path = elf
		if program.disk != "" {
			program.disk = join({here, "..", program.disk})
		}
		append(&programs, program)
	}
}

// `path` made absolute (from the current folder), in the temp allocator;
// as it is if that fails. Paths are kept absolute, so the same file is
// always the same string, and the saved last program opens from anywhere.
absolute :: proc(path: string) -> string {
	full, error := filepath.abs(path, context.temp_allocator)
	return full if error == nil else path
}

// The parts joined into one path (cleaned: "a/b/../c" is "a/c").
@(private = "file")
join :: proc(parts: []string, allocator := context.allocator) -> string {
	path, _ := filepath.join(parts, allocator)
	return path
}

// The program with this ELF path, or -1.
program_find :: proc(path: string) -> int {
	for program, index in programs {
		if program.path == path {
			return index
		}
	}
	return -1
}

// The .s and .c files in `dir`, sorted (the plan's order: k0a, ...,
// t2a, t2b, ...), crt0.s left out (it is part of the C programs).
@(private = "file")
sorted_sources :: proc(dir: string) -> []string {
	infos, error := os.read_all_directory_by_path(dir, context.temp_allocator)
	if error != nil {
		return nil
	}
	names := make([dynamic]string, context.temp_allocator)
	for info in infos {
		source := strings.has_suffix(info.name, ".s") || strings.has_suffix(info.name, ".c")
		if info.type == .Regular && source && info.name != "crt0.s" {
			append(&names, strings.clone(info.name, context.temp_allocator))
		}
	}
	slice.sort(names[:])
	return names[:]
}

// The description and input from a source's header (see the top).
@(private = "file")
read_header :: proc(path: string) -> (program: Program) {
	data, error := os.read_entire_file(path, context.temp_allocator)
	if error != nil {
		return
	}
	description := make([dynamic]string, context.temp_allocator)
	in_description := true
	for line in strings.split_lines(string(data), context.temp_allocator) {
		comment := "#" if strings.has_prefix(line, "#") else "//"
		if !strings.has_prefix(line, comment) {
			break
		}
		text := strings.trim_space(line[len(comment):])
		switch {
		case strings.has_prefix(text, "args:"):
			in_description = false
			words := strings.fields(text[len("args:"):], context.temp_allocator)
			for word, i in words {
				if word == "--input" && i + 1 < len(words) {
					program.input = strings.clone(words[i + 1])
				}
				if word == "--disk" && i + 1 < len(words) {
					program.disk = strings.clone(words[i + 1]) // from TinyLab's folder, as make check runs it
				}
			}
		case strings.has_prefix(text, "expect:"):
			in_description = false
		case in_description:
			append(&description, text)
		}
	}
	program.description = strings.join(description[:], " ")
	return
}

// The description without its "T4c: " in front (the name says it).
@(private = "file")
without_step :: proc(description: string, name: string) -> string {
	colon := strings.index(description, ": ")
	if colon <= 0 || !strings.has_prefix(name, strings.to_lower(description[:colon], context.temp_allocator)) {
		return description
	}
	return description[colon + 2:]
}
