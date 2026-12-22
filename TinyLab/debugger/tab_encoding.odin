package tinydbg

import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Encoding tab: the instruction at pc (the one Step runs next) as
// its 32 bits split into colour-coded fields (encoding.odin), each with
// its name and meaning underneath, then a line on how the fields pick the
// instruction and one on what its immediate works out to:
//
//   0000001  01011  01010  000     01010  0110011
//   funct7   rs2    rs1    funct3  rd     opcode
//   1        a1     a0     0       a0     OP (0x33)
//   R-type: mul a0,a0,a1   (opcode OP + funct7 0000001 + funct3 000)

encoding_panel :: proc() {
	colors := ui.palette()
	pc := m.cpu.pc
	inst, ok := view_read(pc, 4)
	if !ok {
		clay.TextDynamic("pc is outside RAM (or, with paging, not mapped): nothing to fetch", ui.text_config(.Text, colors.text_dim))
		return
	}
	encoding := encoding_of(inst)
	if clay.UI(clay.ID("EncodingFields"))({layout = {childGap = 14, padding = {top = 4, bottom = 6}}}) {
		for field, index in encoding.fields[:encoding.field_count] {
			encoding_field(inst, field, u32(index))
		}
	}
	wrapped_text(panel_ids[.Encoding], encoding_name_line(pc, inst, encoding), ui.text_config(.Text, colors.text))
	if summary := encoding_summary(pc, inst, encoding); summary != "" {
		wrapped_text(panel_ids[.Encoding], summary, ui.text_config(.Text, colors.text))
	}
}

// One field as a small column: bits (in the field's colour), name, meaning.
@(private = "file")
encoding_field :: proc(inst: u32, field: Encoding_Field, index: u32) {
	colors := ui.palette()
	if clay.UI(clay.ID("EncodingField", index))({layout = {layoutDirection = .TopToBottom, childGap = 2}}) {
		clay.TextDynamic(field_bits_text(inst, field), ui.text_config(.Code, field_color(field.kind)))
		clay.TextDynamic(field.label, ui.text_config(.Code_Small, field_color(field.kind)))
		clay.TextDynamic(field_value_text(inst, field), ui.text_config(.Code_Small, colors.text_dim))
	}
}
