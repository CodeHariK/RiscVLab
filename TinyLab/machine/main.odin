package machine

import "core:fmt"
import "core:os"
import "core:strconv"

// tinyemu: runs a program on the TinyLab machine.
//
//   tinyemu <program.bin> [--max-steps N]
//
// The program is a raw image (objcopy -O binary), loaded at RAM_BASE and
// started there. When it stops, tinyemu says why and prints the
// registers.

main :: proc() {
	path := ""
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
		} else if path == "" {
			path = args[i]
		} else {
			usage()
		}
	}
	if path == "" {
		usage()
	}

	image, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		fmt.eprintfln("tinyemu: cannot read %s: %v", path, read_err)
		os.exit(2)
	}
	ram_init(RAM_SIZE_DEFAULT)
	if len(image) > len(ram) {
		fmt.eprintfln("tinyemu: %s is larger than RAM", path)
		os.exit(2)
	}
	copy(ram, image)
	cpu_reset(RAM_BASE)

	steps := 0
	stop := Stop.None
	for stop == .None {
		if steps == max_steps {
			stop = .Step_Limit
			break
		}
		stop = cpu_step()
		steps += 1
	}
	report(stop, steps)
}

usage :: proc() {
	fmt.eprintln("usage: tinyemu <program.bin> [--max-steps N]")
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
	why: string
	switch stop {
	case .None, .Ebreak:
		why = "ebreak"
	case .Illegal:
		why = "illegal instruction"
	case .Misaligned_Jump:
		why = "misaligned jump"
	case .Load_Fault:
		why = "load fault"
	case .Store_Fault:
		why = "store fault"
	case .Fetch_Fault:
		why = "pc outside RAM"
	case .Step_Limit:
		why = "step limit"
	}
	if uart_line_open {
		fmt.println() // the program's last line had no newline: end it
	}
	fmt.printf("stopped: %s at pc=%08x after %d steps", why, cpu.pc, steps)
	if stop == .Load_Fault || stop == .Store_Fault {
		fmt.printf(" (address %08x)", stop_address)
	}
	fmt.println()
	for r in 0 ..< 32 {
		sep := "\n" if r % 4 == 3 else " "
		fmt.printf("%s=%08x%s", REG_NAMES[r], cpu.x[r], sep)
	}
}
