package view

import "core:fmt"
import "core:strings"
import rv "../../core"
import disasm "../../disasm"
import state "../state"
import clay "../../vendor/clay-odin"
import ui "../ui"

// The detailed view of one step: what each part of the CPU did and why,
// with every value that led to it.
//
//   fetch    mem[pc 0x80000010] -> 0x0002a383
//   decode   I-type lw (opcode LOAD 0x03): rd t2 (x7), rs1 t0 (x5), imm 0x0
//   read     t0 = 0x80001000
//   execute  address = t0 0x80001000 + 0x0 = 0x80001000 (numbers)
//   memory   load 4 bytes @ 0x80001000 (numbers) -> 0xa (10), sign-extended
//   write    t2: 0x0 -> 0xa (10)
//
// The emulator is not pipelined: each instruction finishes all of these
// before the next one starts. They are the stages every instruction goes
// through, in the order a simple textbook CPU does them. A stage the
// instruction doesn't use is left empty. The text is built from a
// Timeline_Entry's raw values, only for steps on screen. The execute stage
// (the part with the decisions) is in step_execute.odin.

Stage :: enum {
	Fetch,
	Decode,
	Read,
	Execute,
	Memory,
	Write,
	Path, // not a CPU stage: where in the emulator's code the step ran
}

stage_names := [Stage]string {
	.Fetch   = "fetch",
	.Decode  = "decode",
	.Read    = "read",
	.Execute = "execute",
	.Memory  = "memory",
	.Write   = "write",
	.Path    = "path",
}

// One text per stage; "" for a stage the instruction doesn't use.
Step_Detail :: [Stage]string

step_detail :: proc(session: ^state.Session, entry: state.Timeline_Entry) -> Step_Detail {
	detail: Step_Detail
	// An interrupt is taken at the instruction boundary, before the
	// instruction at the pc: nothing of it runs (it runs after mret).
	if trap, took_trap := entry.trap.?; took_trap && rv.trap_is_interrupt(trap.cause) {
		if entry.record.trap_to_supervisor {
			detail[.Execute] = fmt.tprintf(
				"%v is pending and enabled, and mideleg delegates it: supervisor mode takes it before this instruction, which doesn't run yet (it runs when the handler returns with sret)",
				trap.cause,
			)
		} else {
			detail[.Execute] = fmt.tprintf(
				"%v is pending and enabled: it is taken before this instruction, which doesn't run yet (it runs when the handler returns with mret)",
				trap.cause,
			)
		}
		detail[.Write] = write_text(entry)
		detail[.Path] = path_text(entry)
		return detail
	}
	// With paging, the fetch itself can fault: then nothing was fetched,
	// and only the trap happens.
	if entry.walk_fault != .None && entry.walk_fault_fetch {
		cause := rv.Trap_Cause.Instruction_Access_Fault if entry.walk_fault == .Table_Outside_Ram else .Instruction_Page_Fault
		detail[.Fetch] = fmt.tprintf("pc 0x%x: %s", entry.pc, walk_fault_text(entry))
		detail[.Execute] = trap_handler_text(entry, cause)
		detail[.Write] = write_text(entry)
		detail[.Path] = path_text(entry)
		return detail
	}
	detail[.Fetch] = fetch_text(entry)
	detail[.Decode] = decode_text(entry)
	detail[.Read] = read_text(entry)
	detail[.Execute] = execute_text(session, entry)
	detail[.Memory] = memory_text(session, entry)
	if entry.walk_fault != .None {
		detail[.Memory] = fmt.tprintf("0x%x: %s", entry.data_virtual, walk_fault_text(entry))
	} else if detail[.Memory] != "" {
		detail[.Memory] = fmt.tprintf("%s%s", detail[.Memory], data_marks_text(entry))
	}
	detail[.Write] = write_text(entry)
	detail[.Path] = path_text(entry)
	return detail
}

// "mem[pc 0x80000010] -> 0x0002a383"; with paging, the physical address
// too, and the A bit the fetch sets, if it does. A compressed instruction
// is 2 bytes, and says what it stands for:
//
//   mem[pc 0x80000004] -> 0x0505: 2 bytes, compressed: c.addi a0,1 = addi a0,a0,1
@(private)
fetch_text :: proc(entry: state.Timeline_Entry) -> string {
	at := fmt.tprintf("pc 0x%x", entry.pc)
	if entry.fetch_physical != 0 && entry.fetch_physical != entry.pc {
		at = fmt.tprintf("pc 0x%x, physical 0x%x", entry.pc, entry.fetch_physical)
	}
	bits := fmt.tprintf("0x%08x", entry.instruction)
	if state.entry_size(entry) == 2 {
		short_buffer, full_buffer: [disasm.BUFFER_SIZE]u8
		bits = fmt.tprintf(
			"0x%04x: 2 bytes, compressed: %s = %s",
			entry.raw & 0xFFFF,
			disasm.disassemble(short_buffer[:], entry.pc, entry.raw),
			disasm.disassemble(full_buffer[:], entry.pc, entry.instruction),
		)
	}
	marks := ""
	if entry.fetch_marks_a && entry.record.pte_changes > 0 {
		marks = fmt.tprintf("\nsets A in its page's entry at 0x%x", entry.record.pte_address[0])
	}
	return fmt.tprintf("mem[%s] -> %s%s", at, bits, marks)
}

// The A / D bits a load or store set in its page's entry, on a line of
// its own: "sets A and D in its page's entry at 0x80009020", or "". The
// fetch's change, if it made one, comes first in the record.
@(private)
data_marks_text :: proc(entry: state.Timeline_Entry) -> string {
	record := entry.record
	first := 1 if entry.fetch_marks_a && record.pte_changes > 0 else 0
	opcode := rv.opcode(entry.instruction)
	store := opcode == rv.OPCODE_STORE || (opcode == rv.OPCODE_AMO && rv.funct5(entry.instruction) != rv.AMO_LR)
	text := ""
	for i in first ..< int(record.pte_changes) {
		wanted := (rv.PTE_A | rv.PTE_D) if store else rv.PTE_A
		missing := wanted & ~record.pte_old[i]
		bits := "A and D" if missing == rv.PTE_A | rv.PTE_D else ("D" if missing == rv.PTE_D else "A")
		text = fmt.tprintf("%s\nsets %s in its page's entry at 0x%x", text, bits, record.pte_address[i])
	}
	return text
}

// Why a page walk fails, the reason on a line of its own:
//
//   page fault: the page walk stops at level 0, entry 0x80009020 = 0x0
//   V = 0: nothing is mapped here
@(private)
walk_fault_text :: proc(entry: state.Timeline_Entry) -> string {
	kind := "access fault" if entry.walk_fault == .Table_Outside_Ram else "page fault"
	if entry.walk_fault == .Outside_39_Bits {
		return fmt.tprintf("%s: %s", kind, WALK_FAULT_TEXT[entry.walk_fault])
	}
	return fmt.tprintf(
		"%s: the page walk stops at level %d, entry 0x%x = 0x%x\n%s",
		kind,
		entry.walk_fault_level,
		entry.walk_fault_entry,
		entry.walk_fault_pte,
		WALK_FAULT_TEXT[entry.walk_fault],
	)
}

// Where a trap goes: no handler (the machine stops), supervisor mode's
// handler (delegated), or machine mode's.
@(private)
trap_handler_text :: proc(entry: state.Timeline_Entry, cause: rv.Trap_Cause) -> string {
	if entry.stops {
		return fmt.tprintf("raises %v; no handler is set up (its trap vector's base = 0)", cause)
	}
	if entry.record.trap_to_supervisor {
		return fmt.tprintf("raises %v; medeleg delegates it, so supervisor mode's handler (stvec) at 0x%x runs", cause, entry.next_pc)
	}
	return fmt.tprintf("raises %v; mtvec is set, so the handler at 0x%x runs", cause, entry.next_pc)
}

// A load's or store's address, with its physical address when paging
// translated it: "0x4000 (physical 0x80068000)".
@(private)
access_address_text :: proc(entry: state.Timeline_Entry, virtual: u64) -> string {
	if entry.data_physical != 0 && entry.data_physical != virtual {
		return fmt.tprintf("0x%x (physical 0x%x)", virtual, entry.data_physical)
	}
	return fmt.tprintf("0x%x", virtual)
}

// The emulator functions the step went through, as a tree of calls, each
// with its file: a child is indented under the function that called it
// (rv.STEP_STAGES' parent), so a trap shows up as machine_step's work after
// cpu_step returned, not as part of the instruction:
//
//   machine_step               core/machine.odin
//     cpu_step                 core/cpu.odin
//       execute                core/execute.odin
//         exec_system          core/rv64i_system.odin
//     trap_target              core/trap_entry.odin
//     trap_enter               core/trap_entry.odin
//       trap_enter_machine     core/trap_entry.odin
//
// One line per function; "" for a step recorded without a path.
path_text :: proc(entry: state.Timeline_Entry) -> string {
	path := entry.path
	stages := rv.step_path_stages(&path)
	if len(stages) == 0 {
		return ""
	}
	// Each function's depth: one more than its caller's (machine_step is 0).
	depths := make([]int, len(stages), context.temp_allocator)
	name_width := 0
	for stage, index in stages {
		parent := rv.STEP_STAGES[stage].parent
		for earlier := index - 1; earlier >= 0 && stage != .Machine_Step; earlier -= 1 {
			if stages[earlier] == parent {
				depths[index] = depths[earlier] + 1
				break
			}
		}
		name_width = max(name_width, 2 * depths[index] + len(rv.STEP_STAGES[stage].procedure))
	}
	builder := strings.builder_make(context.temp_allocator)
	for stage, index in stages {
		if index > 0 {
			strings.write_byte(&builder, '\n')
		}
		name := fmt.tprintf("%*s%s", 2 * depths[index], "", rv.STEP_STAGES[stage].procedure)
		fmt.sbprintf(&builder, "%-*s  %s", name_width, name, rv.STEP_STAGES[stage].file)
	}
	return strings.to_string(builder)
}

// The colour a stage's text is drawn in: the path is about the emulator,
// not the instruction, so it is dimmer than the rest.
stage_color :: proc(stage: Stage) -> clay.Color {
	colors := ui.palette()
	return colors.text_dim if stage == .Path else colors.text
}

// The instruction's mnemonic, e.g. "lw" (for a compressed one, the
// instruction it stands for: c.lw's is "lw").
step_mnemonic :: proc(entry: state.Timeline_Entry) -> string {
	buffer: [disasm.BUFFER_SIZE]u8
	text := disasm.disassemble(buffer[:], entry.pc, entry.instruction)
	return strings.clone(first_word(text), context.temp_allocator)
}

// ECALL / EBREAK / MRET: SYSTEM with funct3 = 0. Their rd and rs1 fields
// are zero and mean nothing, so no registers are shown for them.
is_system_call :: proc(instruction: u32) -> bool {
	return rv.opcode(instruction) == rv.OPCODE_SYSTEM && rv.funct3(instruction) == 0
}

// "I-type lw (opcode LOAD 0x03): rd t2 (x7), rs1 t0 (x5), imm 0x0"
@(private)
decode_text :: proc(entry: state.Timeline_Entry) -> string {
	instruction := entry.instruction
	encoding := encoding_of(instruction)
	opcode := rv.opcode(instruction)
	builder := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&builder, "%s %s (opcode %s 0x%02x)", encoding.format, step_mnemonic(entry), opcode_name(opcode), opcode)
	if encoding.format == "unknown" || is_system_call(instruction) {
		return strings.to_string(builder)
	}

	separator := ": "
	for field in encoding.fields[:encoding.field_count] {
		value := field_value(instruction, field)
		part: string
		#partial switch field.kind {
		case .Rd, .Rs1, .Rs2:
			part = fmt.tprintf("%s %s (x%d)", field.label, disasm.register_name(value), value)
		case .Csr:
			part = fmt.tprintf("csr %s (0x%03x)", disasm.csr_name(value), value)
		case:
			continue
		}
		strings.write_string(&builder, separator)
		strings.write_string(&builder, part)
		separator = ", "
	}
	if immediate := immediate_text(entry.pc, instruction, encoding.format); immediate != "" {
		strings.write_string(&builder, separator)
		strings.write_string(&builder, immediate)
	}
	return strings.to_string(builder)
}

// The assembled immediate, as the execute stage will use it.
@(private)
immediate_text :: proc(pc: u64, instruction: u32, format: string) -> string {
	switch format {
	case "I-type":
		return fmt.tprintf("imm %s", signed_text(i64(rv.imm_i(instruction))))
	case "I-type (shift)":
		return fmt.tprintf("shamt %s", value_text(u64((instruction >> 20) & 0x3F)))
	case "I-type (CSR)":
		if rv.funct3(instruction) & 0b100 != 0 {
			return fmt.tprintf("uimm %s", value_text(u64(rv.rs1(instruction))))
		}
	case "S-type":
		return fmt.tprintf("imm %s", signed_text(i64(rv.imm_s(instruction))))
	case "B-type":
		return fmt.tprintf("offset %s", signed_text(i64(rv.imm_b(instruction))))
	case "U-type":
		return fmt.tprintf("imm 0x%x", instruction >> 12)
	case "J-type":
		return fmt.tprintf("offset %s", signed_text(i64(rv.imm_j(instruction))))
	}
	return ""
}

// The registers (and CSR) the instruction reads, with their values then.
@(private)
read_text :: proc(entry: state.Timeline_Entry) -> string {
	instruction := entry.instruction
	if is_system_call(instruction) {
		return ""
	}
	encoding := encoding_of(instruction)
	builder := strings.builder_make(context.temp_allocator)
	for field in encoding.fields[:encoding.field_count] {
		part: string
		#partial switch field.kind {
		case .Rs1:
			part = fmt.tprintf("%s = %s", disasm.register_name(rv.rs1(instruction)), value_text(entry.rs1_value))
		case .Rs2:
			part = fmt.tprintf("%s = %s", disasm.register_name(rv.rs2(instruction)), value_text(entry.rs2_value))
		case .Csr:
			part = fmt.tprintf("%s = %s", disasm.csr_name(rv.csr_address(instruction)), value_text(entry.csr_value))
		case:
			continue
		}
		append_part(&builder, part)
	}
	return strings.to_string(builder)
}

// Loads and stores: the bytes moved, and which variable they belong to.
@(private)
memory_text :: proc(session: ^state.Session, entry: state.Timeline_Entry) -> string {
	instruction := entry.instruction
	if entry.trap != nil {
		return ""
	}
	size := u64(1) << (rv.funct3(instruction) & 0b11)
	switch rv.opcode(instruction) {
	case rv.OPCODE_LOAD:
		address := entry.rs1_value + rv.imm_i(instruction)
		physical := state.physical_or(entry.inputs, address)
		if place, on_device := device_place(session, physical, false); on_device {
			return fmt.tprintf("read %s from the device register %s -> %s", bytes_text(size), place, device_value_text(session, physical, false, entry.load_value))
		}
		extension := "zero-extended" if rv.funct3(instruction) >= 0b100 else "sign-extended"
		if size == 8 {
			extension = "all 64 bits"
		}
		text := fmt.tprintf(
			"load %s @ %s%s -> 0x%s, %s",
			bytes_text(size),
			access_address_text(entry, address),
			state.symbol_label(session, physical),
			hex_digits(entry.load_value, size),
			extension,
		)
		if entry.record.register_changed {
			text = fmt.tprintf("%s -> %s", text, value_text(entry.register_new))
		}
		return text
	case rv.OPCODE_AMO:
		return atomic_memory_text(session, entry, size)
	case rv.OPCODE_STORE:
		record := entry.record
		if place, on_device := device_place(session, record.memory_address, true); on_device {
			return fmt.tprintf(
				"write %s of %s to the device register %s: %s",
				bytes_text(size),
				disasm.register_name(rv.rs2(instruction)),
				place,
				device_value_text(session, record.memory_address, true, entry.rs2_value),
			)
		}
		virtual := entry.data_virtual if entry.data_virtual != 0 else record.memory_address
		return fmt.tprintf(
			"store the low %s of %s @ %s%s: %s -> %s",
			bytes_text(size),
			disasm.register_name(rv.rs2(instruction)),
			access_address_text(entry, virtual),
			state.symbol_label(session, record.memory_address),
			value_text(record.memory_old),
			value_text(entry.memory_new),
		)
	}
	return ""
}

// LR: the load and the reservation; SC: the store, or why it didn't
// happen; AMO: the old value read and the new one written, in one step.
@(private)
atomic_memory_text :: proc(session: ^state.Session, entry: state.Timeline_Entry, size: u64) -> string {
	instruction := entry.instruction
	address := entry.rs1_value
	at := access_address_text(entry, address)
	place := state.symbol_label(session, state.physical_or(entry.inputs, address))
	switch rv.funct5(instruction) {
	case rv.AMO_LR:
		return fmt.tprintf("load %s @ %s%s -> 0x%s, and reserve it for an SC", bytes_text(size), at, place, hex_digits(entry.load_value, size))
	case rv.AMO_SC:
		if !entry.record.memory_changed {
			return "nothing stored: the reservation didn't hold"
		}
		return fmt.tprintf("store %s @ %s%s: %s -> %s", bytes_text(size), at, place, value_text(entry.record.memory_old), value_text(entry.memory_new))
	}
	return fmt.tprintf(
		"in one step: read 0x%s @ %s%s, write %s back",
		hex_digits(entry.load_value, size),
		at,
		place,
		value_text(entry.memory_new),
	)
}

// `size` bytes of `value` as hex, all digits shown: 0000000a.
@(private)
hex_digits :: proc(value: u64, size: u64) -> string {
	switch size {
	case 1:
		return fmt.tprintf("%02x", value)
	case 2:
		return fmt.tprintf("%04x", value)
	case 4:
		return fmt.tprintf("%08x", value)
	}
	return fmt.tprintf("%016x", value)
}

// The registers and CSRs the step changed: old -> new.
@(private)
write_text :: proc(entry: state.Timeline_Entry) -> string {
	record := entry.record
	if entry.stops {
		return "nothing: the machine stops"
	}
	if trap, took_trap := entry.trap.?; took_trap {
		if entry.record.trap_to_supervisor {
			return fmt.tprintf(
				"delegated (%s): sepc <- 0x%x, scause <- %s (%v), stval <- %s, sstatus: SPIE <- SIE, SIE <- 0, SPP <- %v; privilege <- Supervisor; pc <- stvec 0x%x",
				"mideleg" if rv.trap_is_interrupt(trap.cause) else "medeleg",
				entry.pc,
				value_text(u64(trap.cause)),
				trap.cause,
				value_text(trap.value),
				entry.record.privilege,
				entry.next_pc,
			)
		}
		return fmt.tprintf(
			"mepc <- 0x%x, mcause <- %s (%v), mtval <- %s, mstatus: MPIE <- MIE, MIE <- 0, MPP <- %v; privilege <- Machine; pc <- mtvec 0x%x",
			entry.pc,
			value_text(u64(trap.cause)),
			trap.cause,
			value_text(trap.value),
			entry.record.privilege,
			entry.next_pc,
		)
	}
	builder := strings.builder_make(context.temp_allocator)
	if record.register_changed {
		append_part(
			&builder,
			fmt.tprintf(
				"%s: %s -> %s",
				disasm.register_name(record.register_index),
				value_text(record.register_old),
				value_text(entry.register_new),
			),
		)
	} else if writes_rd(entry.instruction) && rv.rd(entry.instruction) == 0 {
		append_part(&builder, "nothing: rd is zero, so the result is dropped")
	}
	if record.csr_changed {
		append_part(
			&builder,
			fmt.tprintf("%s: %s -> %s", disasm.csr_name(record.csr_address), value_text(record.csr_old), value_text(entry.csr_new)),
		)
	}
	if strings.builder_len(builder) == 0 && !record.memory_changed {
		return "no register changed"
	}
	return strings.to_string(builder)
}

// True if the instruction format has an rd field.
@(private)
writes_rd :: proc(instruction: u32) -> bool {
	if is_system_call(instruction) {
		return false
	}
	encoding := encoding_of(instruction)
	for field in encoding.fields[:encoding.field_count] {
		if field.kind == .Rd {
			return true
		}
	}
	return false
}

// Joins parts with ", ".
append_part :: proc(builder: ^strings.Builder, text: string) {
	if strings.builder_len(builder^) > 0 {
		strings.write_string(builder, ", ")
	}
	strings.write_string(builder, text)
}
