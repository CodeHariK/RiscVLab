package machine

// The whole machine, for the front ends (cli/: tinyemu; debugger/:
// tinydbg): load a program into a freshly reset machine, then cpu_step
// (cpu.odin) runs it a step at a time. The machine never touches files
// or the terminal: the front end reads the program file, and hands it
// the UART's typed input and a place for its output (uart_output).

// Everything back to how the machine starts (docs/machine.md: Starting),
// with `file` (an ELF file) loaded, `input` waiting at the UART as typed
// input, and `disk_image` in the disk (a copy: the machine never changes
// it; nil: no disk). error is "" when it loaded, else why not.
machine_load :: proc(file: []u8, input: []u8, disk_image: []u8 = nil, ram_size: u32 = RAM_SIZE_DEFAULT) -> (error: string) {
	if len(ram) != int(ram_size) {
		delete(ram)
		ram_init(ram_size)
	} else {
		for &b in ram {
			b = 0
		}
	}
	entry, load_error := elf_load(file)
	if load_error != "" {
		return load_error
	}
	cpu_reset(entry) // the registers, the mode, the time, the CSRs
	next_pc = 0
	fault_address = 0
	effect = {}
	uart_control = 0
	uart_input = input
	uart_input_next = 0
	intc_enable = 0
	disk_reset(disk_image)
	return ""
}
