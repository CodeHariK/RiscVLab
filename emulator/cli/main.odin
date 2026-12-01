package rvemu

import "core:fmt"
import "core:os"
import rv "../core"
import devices "../devices"
import loader "../loader"

// rvemu: command-line front end for the RiscVOdin core.
// Runs a program (ELF executable or raw binary) and reports how it stopped;
// can also trace every instruction, list a program's disassembly, or
// self-test undo. What the program prints (to the UART) goes to stdout;
// the report and the trace go to stderr.
main :: proc() {
	os.exit(run())
}

// Separate from `main` so deferred cleanup runs before os.exit.
run :: proc() -> int {
	options, ok := parse_options(os.args)
	if !ok {
		print_usage()
		return 2
	}
	if !options_fit_build(options) {
		return 2
	}

	image, image_ok := read_program(options.program_path)
	if !image_ok {
		return 1
	}
	defer delete(image)

	// Only the undo check needs history; normal runs skip recording.
	history_capacity := rv.HISTORY_CAPACITY_DEFAULT if options.mode == .Check_Undo else 0
	machine := rv.machine_create(rv.RAM_SIZE_DEFAULT, history_capacity)
	defer rv.machine_destroy(&machine)
	// The devices of QEMU's virt board that exist so far.
	disk: []u8
	if options.disk_path != "" {
		disk_ok: bool
		disk, disk_ok = read_program(options.disk_path) // any file: its bytes
		if !disk_ok {
			return 1
		}
	}
	defer delete(disk) // the device keeps its own copy
	devices.clint_attach(&machine)
	plic := devices.plic_attach(&machine.bus)
	uart := devices.uart_attach(&machine.bus)
	devices.plic_connect_uart(plic, uart)
	virtio := devices.virtio_attach(&machine.bus, disk)
	devices.plic_connect_virtio(plic, virtio)

	program, load_error := loader.load_program(&machine, image)
	if load_error != nil {
		print_load_error(options.program_path, load_error)
		return 1
	}
	if options.input != "" {
		devices.uart_input(uart, transmute([]u8)options.input)
		rv.machine_update_interrupts(&machine) // the UART may now raise its line
	}

	switch options.mode {
	case .Run:
		if options.console {
			console := live_console_start()
			result, quit, seen := run_with_console(&machine, uart, options.max_steps, options.trace, &console, options.until[:])
			live_console_stop(&console)
			if quit {
				fmt.eprintfln("\nrvemu: quit (Ctrl-A x) after %d steps", result.steps)
				return 0
			}
			if seen != "" {
				return report_until(seen, result.steps)
			}
			return report_result(&machine, result)
		}
		result, _, seen := run_with_console(&machine, uart, options.max_steps, options.trace, until = options.until[:])
		if seen != "" {
			return report_until(seen, result.steps)
		}
		return report_result(&machine, result)
	case .Check_Undo:
		return check_undo(&machine, options.max_steps)
	case .Disassemble:
		print_disassembly(&machine, program)
	}
	return 0
}

// One of --until's texts was printed: the run ends there, exit code 0
// (which text it was is for the caller to judge).
@(private = "file")
report_until :: proc(text: string, steps: u64) -> int {
	fmt.eprintfln("\nrvemu: stopped after %d steps: the program printed \"%s\"", steps, text)
	return 0
}
