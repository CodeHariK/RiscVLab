package tinyemu

import "core:fmt"
import "core:os"
import "core:strconv"
import m "../machine"

// tinyemu: runs a program on the TinyLab machine.
//
//   tinyemu <program.elf> [--trace] [--input TEXT] [--disk FILE] [--max-steps N] [--peek ADDRESS]
//   tinyemu <program.elf> --disasm [--short]
//
// The program is a 32-bit RISC-V ELF file (machine/elf.odin). When it
// stops, tinyemu says why and prints the registers. --trace prints each
// instruction as it runs (trace.odin), on stderr, so the program's own
// output stays on stdout. --input gives the UART typed input: all of it
// waiting from the start, as if typed ahead. --disasm lists the program's
// code instead of running it (--short: in shorthand, mv, li, ret, ...).
// --peek adds the word at ADDRESS (hex) to the report, for a test that
// checks memory: mem[81ffff80]=11111111. --disk gives the disk an image
// (machine/disk.odin): the run works on a copy, the file never changes.

main :: proc() {
	path := ""
	trace := false
	disasm := false
	short := false
	input := ""
	disk_path := ""
	max_steps := 1_000_000
	peek: Maybe(u32)
	args := os.args[1:]
	for i := 0; i < len(args); i += 1 {
		if args[i] == "--max-steps" && i + 1 < len(args) {
			n, ok := strconv.parse_int(args[i + 1])
			if !ok || n <= 0 {
				fmt.eprintln("tinyemu: --max-steps needs a positive number")
				os.exit(2)
			}
			max_steps = n
			i += 1
		} else if args[i] == "--peek" && i + 1 < len(args) {
			address, ok := strconv.parse_u64_of_base(args[i + 1], 16)
			if !ok {
				fmt.eprintln("tinyemu: --peek needs a hex address")
				os.exit(2)
			}
			peek = u32(address)
			i += 1
		} else if args[i] == "--trace" {
			trace = true
		} else if args[i] == "--disasm" {
			disasm = true
		} else if args[i] == "--short" {
			short = true
		} else if args[i] == "--input" && i + 1 < len(args) {
			input = args[i + 1]
			i += 1
		} else if args[i] == "--disk" && i + 1 < len(args) {
			disk_path = args[i + 1]
			i += 1
		} else if path == "" {
			path = args[i]
		} else {
			usage()
		}
	}
	if path == "" {
		usage()
	}

	file, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		fmt.eprintfln("tinyemu: cannot read %s: %v", path, read_err)
		os.exit(2)
	}
	disk_image: []u8 // no --disk: no disk (SIZE 0)
	if disk_path != "" {
		image, disk_err := os.read_entire_file(disk_path, context.allocator)
		if disk_err != nil {
			fmt.eprintfln("tinyemu: cannot read %s: %v", disk_path, disk_err)
			os.exit(2)
		}
		disk_image = image
	}
	if error := m.machine_load(file, transmute([]u8)input, disk_image); error != "" {
		fmt.eprintfln("tinyemu: cannot load %s: %s", path, error)
		os.exit(2)
	}
	if disasm {
		list_code(short)
		return
	}
	m.uart_output = terminal_output

	steps := 0
	stop := m.Stop.None
	for stop == .None {
		if steps == max_steps {
			stop = .Step_Limit
			break
		}
		pc := m.cpu.pc
		stop = m.cpu_step()
		steps += 1
		if trace {
			trace_step(pc)
		}
	}
	report(stop, steps)
	if address, has_peek := peek.?; has_peek {
		if word, ok := m.ram_read(address, 4); ok {
			fmt.printfln("mem[%08x]=%08x", address, word)
		} else {
			fmt.printfln("mem[%08x]: not in RAM", address)
		}
	}
}

usage :: proc() {
	fmt.eprintln("usage: tinyemu <program.elf> [--trace] [--input TEXT] [--disk FILE] [--max-steps N] [--peek ADDRESS]")
	fmt.eprintln("       tinyemu <program.elf> --disasm [--short]")
	os.exit(2)
}

// Did the program's output end in the middle of a line? (So the stop
// report starts on a line of its own.)
line_open: bool

// The UART's output: to the terminal, at once.
terminal_output :: proc(c: u8) {
	os.write(os.stdout, []u8{c})
	line_open = c != '\n'
}

// --disasm: every word of the program's code, as address, bits, text:
//   80000000 02a00513 addi a0,zero,42
// With --short, in shorthand (pseudo-instructions, disasm_short.odin):
//   80000000 02a00513 li a0,42
list_code :: proc(short: bool) {
	buffer: [64]u8
	for address := m.code_start; address + 4 <= m.code_end; address += 4 {
		inst, _ := m.ram_read(address, 4)
		text := m.disassemble_short(buffer[:], address, inst) if short else m.disassemble(buffer[:], address, inst)
		fmt.printfln("%08x %08x %s", address, inst, text)
	}
}

// Why it stopped, then pc and the registers, four to a line:
//   stopped: breakpoint at pc=80000004 after 2 steps
//   scause=00000003 stval=00000000 mode=kernel
//   zero=00000000 ra=00000000 sp=82000000 gp=00000000
report :: proc(stop: m.Stop, steps: int) {
	if line_open {
		fmt.println() // the program's last line had no newline: end it
	}
	why: string
	switch stop {
	case .Step_Limit:
		why = "step limit"
	case .Frame_Fault:
		why = "a trap's frame couldn't be written (where sp or sscratch points: not RAM, or with paging no page the kernel may write)"
	case .Wait_Forever:
		why = "wfi with nothing left that could wake it"
	case .None:
		why = "?"
	case .Ebreak, .Ecall, .Illegal, .Misaligned_Jump, .Load_Fault, .Store_Fault, .Fetch_Fault, .Fetch_Page_Fault, .Load_Page_Fault, .Store_Page_Fault, .Interrupt:
		why = m.cause_name(m.csrs.scause) // a trap with no handler (stvec 0)
	}
	fmt.printfln("stopped: %s at pc=%08x after %d steps", why, m.cpu.pc, steps)
	if stop != .Step_Limit && stop != .Wait_Forever {
		mode := "kernel" if m.cpu.mode == .Kernel else "user"
		fmt.printfln("scause=%08x stval=%08x mode=%s", m.csrs.scause, m.csrs.stval, mode)
	}
	for r in 0 ..< 32 {
		sep := "\n" if r % 4 == 3 else " "
		fmt.printf("%s=%08x%s", m.REGISTER_NAMES[r], m.cpu.x[r], sep)
	}
}
