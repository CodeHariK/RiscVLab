package machine

import "core:fmt"
import "core:os"
import "core:strconv"

// tinyemu: runs a program on the TinyLab machine.
//
//   tinyemu <program.elf> [--trace] [--input TEXT] [--max-steps N]
//
// The program is a 32-bit RISC-V ELF file (elf.odin). When it stops,
// tinyemu says why and prints the registers. --trace prints each
// instruction as it runs (trace.odin), on stderr, so the program's own
// output stays on stdout. --input gives the UART typed input: all of it
// waiting from the start, as if typed ahead.

main :: proc() {
	path := ""
	trace := false
	max_steps := 1_000_000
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
		} else if args[i] == "--trace" {
			trace = true
		} else if args[i] == "--input" && i + 1 < len(args) {
			uart_input = transmute([]u8)args[i + 1] // typed ahead: waiting from the start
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
	ram_init(RAM_SIZE_DEFAULT)
	entry, load_err := elf_load(file)
	if load_err != "" {
		fmt.eprintfln("tinyemu: cannot load %s: %s", path, load_err)
		os.exit(2)
	}
	cpu_reset(entry)

	steps := 0
	stop := Stop.None
	for stop == .None {
		if steps == max_steps {
			stop = .Step_Limit
			break
		}
		pc := cpu.pc
		stop = cpu_step()
		steps += 1
		if trace {
			trace_step(pc)
		}
	}
	report(stop, steps)
}

usage :: proc() {
	fmt.eprintln("usage: tinyemu <program.elf> [--trace] [--input TEXT] [--max-steps N]")
	os.exit(2)
}

// The ABI names of x0..x31, as assemblers and traces use them.
REG_NAMES := [32]string {
	"zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
	"s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5",
	"a6", "a7", "s2", "s3", "s4", "s5", "s6", "s7",
	"s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6",
}

// Why it stopped, then pc and the registers, four to a line:
//   stopped: ebreak at pc=80000004 after 2 steps
//   zero=00000000 ra=00000000 sp=82000000 gp=00000000
report :: proc(stop: Stop, steps: int) {
	if uart_line_open {
		fmt.println() // the program's last line had no newline: end it
	}
	why: string
	switch stop {
	case .Step_Limit:
		why = "step limit"
	case .Wait_Forever:
		why = "wfi with nothing left that could wake it"
	case .Frame_Fault:
		why = "a trap's frame couldn't be written (sp or sscratch not in RAM)"
	case .None:
		why = "?"
	case .Ebreak, .Ecall, .Illegal, .Misaligned_Jump, .Load_Fault, .Store_Fault, .Fetch_Fault, .Interrupt:
		why = cause_name(csrs.scause) // a trap with no handler (stvec 0)
	}
	fmt.printfln("stopped: %s at pc=%08x after %d steps", why, cpu.pc, steps)
	if stop != .Step_Limit && stop != .Wait_Forever {
		mode := "kernel" if cpu.mode == .Kernel else "user"
		fmt.printfln("scause=%08x stval=%08x mode=%s", csrs.scause, csrs.stval, mode)
	}
	for r in 0 ..< 32 {
		sep := "\n" if r % 4 == 3 else " "
		fmt.printf("%s=%08x%s", REG_NAMES[r], cpu.x[r], sep)
	}
}
