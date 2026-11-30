package view

import "core:fmt"
import clay "../../vendor/clay-odin"
import disasm "../../disasm"
import rv "../../core"
import ui "../ui"
import state "../state"

// The Encoding tab: the next instruction's 32 bits as colour-coded
// fields (encoding.odin), then what it reads, computes and writes.

// The instruction at the PC as 32 bits split into colour-coded fields
// (see encoding.odin), each with its name and meaning underneath, then
// what it reads, computes and writes.
@(private)
tab_encoding :: proc(session: ^state.Session) {
	colors := ui.palette()
	pc := session.machine.cpu.pc
	peek, ok := rv.machine_peek_instruction(&session.machine, pc)
	if !ok {
		// Not mapped (paging on), or not in RAM.
		note := state.pc_note(session)
		clay.TextDynamic(note if note != "" else "pc is outside memory", ui.text_config(.Text, colors.text_dim))
		return
	}
	// A compressed instruction: its own 16 bits first, in its format, then
	// the 4-byte instruction it stands for (what runs), as for any other.
	if peek.size == 2 {
		compressed_encoding_strip(pc, peek)
	}
	instruction := peek.instruction
	encoding := encoding_of(instruction)

	if clay.UI(clay.ID("EncodingFields"))({layout = {childGap = 16, padding = {top = 4, bottom = 6}}}) {
		for field, index in encoding.fields[:encoding.field_count] {
			encoding_field(instruction, field, u32(index))
		}
	}
	wrapped_text(encoding_name_line(pc, instruction, encoding), ui.text_config(.Text, colors.text))
	if summary := encoding_summary(pc, instruction, encoding); summary != "" {
		wrapped_text(summary, ui.text_config(.Text, colors.text))
	}
	instruction_effect(session)
}

// What the next instruction reads, computes, moves to or from memory and
// writes, results included, and the emulator functions that do it: those
// stages of the preview (step_detail.odin).
// All its stages, and those of every earlier step, are in Steps -> Detailed.
@(private)
instruction_effect :: proc(session: ^state.Session) {
	entry, has_preview := session.preview.?
	if !has_preview {
		return
	}
	if clay.UI(clay.ID("InstructionEffect"))({layout = {layoutDirection = .TopToBottom, padding = {top = 8}}}) {
		detail := step_detail(session, entry)
		for stage in ([]Stage{.Read, .Execute, .Memory, .Write}) {
			if detail[stage] != "" {
				detail_line(stage_names[stage], detail[stage], stage_color(stage))
			}
		}
	}
}

// One field as a small column: bits (in the field's colour), name, meaning.
@(private)
encoding_field :: proc(instruction: u32, field: Encoding_Field, index: u32) {
	colors := ui.palette()
	if clay.UI(clay.ID("EncodingField", index))({layout = {layoutDirection = .TopToBottom, childGap = 2}}) {
		clay.TextDynamic(field_bits_text(instruction, field), ui.text_config(.Code, field_color(field.kind)))
		clay.TextDynamic(field.label, ui.text_config(.Code_Small, field_color(field.kind)))
		clay.TextDynamic(field_value_text(instruction, field), ui.text_config(.Code_Small, colors.text_dim))
	}
}

@(private)
DETAIL_LABEL_WIDTH :: 80
DETAIL_GAP :: 10

detail_line :: proc(label: string, text: string, color: clay.Color) {
	colors := ui.palette()
	if clay.UI()({layout = {sizing = {width = clay.SizingGrow()}, childGap = DETAIL_GAP, padding = {top = 2, bottom = 2}}}) {
		if clay.UI()({layout = {sizing = {width = clay.SizingFixed(DETAIL_LABEL_WIDTH)}}}) {
			clay.TextDynamic(label, ui.text_config(.Text, colors.accent))
		}
		// The text wraps in the rest of the tab area's width (see
		// wrapped_text: in a clipping area, text only wraps in a box
		// given a width).
		sizing := clay.Sizing{width = clay.SizingGrow()}
		if width, found := tab_area_width(); found {
			sizing.width = clay.SizingFixed(max(width - DETAIL_LABEL_WIDTH - DETAIL_GAP, 100))
		}
		if clay.UI()({layout = {sizing = sizing}}) {
			clay.TextDynamic(text, ui.text_config(.Text, color))
		}
	}
}

// A compressed instruction's 16 bits, field by field (compressed_encoding.odin),
// and the line that leads to the 4-byte instruction it stands for:
//
//   010      1          01001    11111      01
//   funct3   imm[5]     rd       imm[4:0]   op
//   0x2      0x1        s1 (x9)  0x1f       quadrant 1
//   CI-type, compressed: c.li s1,-1 stands for addi s1,zero,-1:
@(private = "file")
compressed_encoding_strip :: proc(pc: u64, peek: rv.Instruction_Peek) {
	colors := ui.palette()
	short_buffer, full_buffer: [disasm.BUFFER_SIZE]u8
	short_text := disasm.disassemble(short_buffer[:], pc, peek.raw)
	encoding, ok := compressed_encoding_of(peek.raw)
	if !ok {
		wrapped_text(fmt.tprintf("0x%04x: not a valid compressed instruction (Illegal_Instruction)", peek.raw), ui.text_config(.Text, colors.text))
		return
	}
	if clay.UI(clay.ID("CompressedFields"))({layout = {childGap = 16, padding = {top = 4, bottom = 6}}}) {
		for field, index in encoding.fields[:encoding.field_count] {
			encoding_field(peek.raw, field, u32(index) + 100) // ids apart from the 4-byte strip's
		}
	}
	wrapped_text(
		fmt.tprintf(
			"%s, compressed (2 bytes): %s stands for %s, below:",
			encoding.format,
			short_text,
			disasm.disassemble(full_buffer[:], pc, peek.instruction),
		),
		ui.text_config(.Text, colors.accent),
	)
}

