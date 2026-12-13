package tinydbg

import "core:fmt"
import "core:strings"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Path tab (bottom row, beside Encoding): the emulator functions the
// last step went through, as a tree of calls, each with its file and
// line, so you can open the code that just ran (machine/path.odin
// records it):
//
//   the last step: 80000024  ecall
//   cpu_step              machine/cpu.odin:91
//     interrupt_to_take   machine/interrupts.odin:59
//     execute             machine/cpu.odin:127
//       exec_system       machine/rv32i.odin:212
//     trap_cause          machine/trap.odin:33
//     take_trap           machine/trap.odin:89
//
// Encoding shows the next instruction, Path the last one: the ">" line
// in Disassembly.

path_tab :: proc(session: ^Session) {
	colors := ui.palette()
	if !session.has_last {
		wrapped_text(panel_ids[.Path], "No step yet: Step runs one, and its path shows here.", ui.text_config(.Code_Small, colors.text_dim))
		return
	}
	last := session.last
	what := "(no instruction ran: an interrupt was taken first)"
	if last.fetched {
		buffer: [64]u8
		what = m.disassemble(buffer[:], session.last_pc, last.inst)
	}
	wrapped_text(panel_ids[.Path], fmt.tprintf("the last step: %08x  %s", session.last_pc, what), ui.text_config(.Code_Small, colors.text_dim))
	path := last.path
	stages := path.stages[:path.count]
	depths := make([]int, len(stages), context.temp_allocator)
	width := 0
	for stage, i in stages {
		parent := m.STAGES[stage].parent
		for earlier := i - 1; earlier >= 0 && stage != .Cpu_Step; earlier -= 1 {
			if stages[earlier] == parent {
				depths[i] = depths[earlier] + 1
				break
			}
		}
		width = max(width, 2 * depths[i] + len(m.STAGES[stage].procedure))
	}
	builder := strings.builder_make(context.temp_allocator)
	for stage, i in stages {
		name := fmt.tprintf("%*s%s", 2 * depths[i], "", m.STAGES[stage].procedure)
		fmt.sbprintf(&builder, "%-*s  %s:%d\n", width, name, m.STAGES[stage].file, path.lines[i])
	}
	wrapped_text(panel_ids[.Path], strings.trim_right(strings.to_string(builder), "\n"), ui.text_config(.Code_Small, colors.text))
}
