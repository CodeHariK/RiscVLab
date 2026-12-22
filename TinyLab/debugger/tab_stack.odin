package tinydbg

import "core:fmt"
import "core:strings"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The Stack tab (side panel): the words from the top of the stack sp is
// on (RAM's top, or a kernel stack a trap from user mode moved to:
// calls.odin) down to sp, drawn the way the stack grows (the oldest frame at the top,
// the newest at the bottom, sp last), each frame under a heading:
//
//   calls: _start > main > sum_of_squares > square
//   main, called from _start                      16 bytes
//     81fffffc  80000004  saved ra: back to _start+0x4
//     81fffff8  00000000  saved s0: the caller's frame pointer
//   sum_of_squares, called from main+0x18         32 bytes
//     ...
//   square, called from sum_of_squares+0x20       32 bytes
//     81ffffcc  8000005c  saved ra: back to sum_of_squares+0x24
//     81ffffb0  00000000  <- sp
//
// The frames come from the calls the program is inside (calls.odin): a
// frame is the stack between sp at its call and sp at the next one. In
// a gcc frame, ra is saved at its top (-4) and s0 below it (-8): those
// words are named when they hold what was saved (s0 as the caller's
// frame pointer at -O0, else a value the caller keeps in it). A trap frame
// (the CPU's 144 bytes) is named slot by slot. The word the next
// instruction loads or stores is coloured as in the Memory tab, and
// what the last step stored has the changed background.

STACK_ROW_HEIGHT :: 18

Stack_Frame :: struct {
	low, high: u32, // [low, high): its words
	name:      string, // its function
	caller:    string, // where it was called from; "" for the first
	call:      Call, // what the call saved (the first frame has none)
	has_call:  bool,
}

stack_tab :: proc(session: ^Session) {
	colors := ui.palette()
	sp := m.cpu.x[2]
	if !view_in_ram(sp, 4) && !view_in_ram(sp - 4, 4) { // (sp - 4: an empty stack, sp at its top)
		wrapped_text(panel_ids[.Side], fmt.tprintf("sp = %08x isn't in RAM (or, with paging, not mapped): there is no stack there.", sp), ui.text_config(.Code_Small, colors.text_dim))
		return
	}
	fresh := new_stack_at(sp) // for an sp that just moved somewhere new (the next step records it)
	stack := stack_in_use(session.stacks[:], sp)
	if stack == nil {
		stack = &fresh
	}
	frames := stack_frames(session, stack)
	chain := make([dynamic]string, context.temp_allocator)
	for frame in frames {
		append(&chain, frame.name)
	}
	wrapped_text(panel_ids[.Side], fmt.tprintf("calls: %s", strings.join(chain[:], " > ", context.temp_allocator)), ui.text_config(.Code_Small, colors.accent))

	top := stack.top
	rows := 30
	if box, found := panel_box(.Side); found {
		rows = max(6, (int(box.height) - 130) / STACK_ROW_HEIGHT)
	}
	// The newest words are the ones to see: if all of them don't fit,
	// the oldest are left out (a line says how many).
	shown_top := top
	words := int(top - sp) / 4
	budget := rows - len(frames) - len(stack.traps)
	if words > budget {
		shown_top = sp + u32(4 * max(budget, 1))
		wrapped_text(panel_ids[.Side], fmt.tprintf("(%d older word%s above, to %08x)", (top - shown_top) / 4, "" if top - shown_top == 4 else "s", top), ui.text_config(.Code_Small, colors.text_dim))
	}
	if sp == top {
		wrapped_text(panel_ids[.Side], fmt.tprintf("the stack is empty: sp = %08x, its top", sp), ui.text_config(.Code_Small, colors.text_dim))
		return
	}

	next := next_access()
	stored := Access{}
	if session.has_last && session.last.store_size != 0 {
		stored = {.Store, session.last.store_addr, session.last.store_size}
	}
	table := make([dynamic]ui.Table_Row, 0, rows + 8, context.temp_allocator)
	for address := shown_top - 4; ; address -= 4 {
		frame := frame_at(frames[:], address)
		trap_frame, in_trap := trap_frame_at(stack, address)
		if in_trap && (address == trap_frame + m.FRAME_SIZE - 4 || address == shown_top - 4) {
			heading(&table, "trap frame: pushed by the CPU, iret loads it back", "144 bytes")
		} else if !in_trap && (address == frame.high - 4 || address == shown_top - 4) {
			name := frame.name if frame.caller == "" else fmt.tprintf("%s, called from %s", frame.name, frame.caller)
			heading(&table, name, fmt.tprintf("%d bytes", frame.high - frame.low))
		}
		word, _ := view_read(address, 4)
		note := trap_slot(address - trap_frame) if in_trap else frame_note(session, frame, address, word)
		if address == sp {
			note = "<- sp" if note == "" else fmt.tprintf("%s  <- sp", note)
		}
		row := ui.Table_Row{
			cells = ui.cells(
				{text = fmt.tprintf("  %08x", address), color = colors.text_dim},
				{text = fmt.tprintf("%08x", word)},
				{text = note, color = colors.text_dim},
			),
		}
		if access_overlaps(stored, address, 4) {
			row.background = colors.changed
		}
		if access_overlaps(next, address, 4) {
			row.background = colors.current_line
			row.color = field_color(Field_Kind.Rs1 if next.kind == .Load else Field_Kind.Rd)
		}
		append(&table, row)
		if address <= sp {
			break
		}
	}
	options := ui.TABLE_LIST
	if box, found := panel_box(.Side); found {
		options.width = box.width - 2 * ui.PANEL_PADDING
	}
	ui.table(clay.ID("StackTable"), table[:], options)
}

// The frames on `stack`, oldest first: one for the code that ran first
// on it (never called: the program's start, or a trap handler), then one
// per call.
@(private = "file")
stack_frames :: proc(session: ^Session, stack: ^Stack) -> [dynamic]Stack_Frame {
	frames := make([dynamic]Stack_Frame, context.temp_allocator)
	calls := stack.calls[:]
	top := stack.top
	sp := m.cpu.x[2]
	first := Stack_Frame{low = sp, high = top}
	first.name = function_name(session, calls[0].return_address - 4 if len(calls) > 0 else m.cpu.pc)
	if len(calls) > 0 {
		first.low = calls[0].sp
	}
	append(&frames, first)
	for call, i in calls {
		frame := Stack_Frame{low = sp, high = call.sp, call = call, has_call = true}
		if i + 1 < len(calls) {
			frame.low = calls[i + 1].sp
		}
		frame.name = function_name(session, call.function)
		frame.caller = strings.trim(symbol_offset_text(session.symbols[:], call.return_address - 4), "<>")
		append(&frames, frame)
	}
	return frames
}

// The function `address` is in ("?" if the program has no names).
@(private = "file")
function_name :: proc(session: ^Session, address: u32) -> string {
	code := code_address(address) // (a user program's code runs at another address)
	if code < m.code_start || code >= m.code_end {
		return "?"
	}
	text := symbol_offset_text(session.symbols[:], code)
	if text == "" {
		return "?"
	}
	text = strings.trim(text, "<>")
	if plus := strings.index_byte(text, '+'); plus >= 0 {
		text = text[:plus]
	}
	return text
}

// The frame holding `address` (the newest whose range has it).
@(private = "file")
frame_at :: proc(frames: []Stack_Frame, address: u32) -> Stack_Frame {
	for i := len(frames) - 1; i >= 0; i -= 1 {
		if address >= frames[i].low && address < frames[i].high {
			return frames[i]
		}
	}
	return frames[len(frames) - 1]
}

// The trap frame holding `address`, if one does (a trap being handled).
@(private = "file")
trap_frame_at :: proc(stack: ^Stack, address: u32) -> (u32, bool) {
	for frame in stack.traps {
		if address >= frame && address < frame + m.FRAME_SIZE {
			return frame, true
		}
	}
	return 0, false
}

// A trap frame's slot: pc at 0, xn at 4n, the status word at 128.
@(private = "file")
trap_slot :: proc(offset: u32) -> string {
	switch {
	case offset == 0:
		return "saved pc"
	case offset == m.FRAME_STATUS:
		return "saved status (SPP, SPIE)"
	case offset < 128:
		n := offset / 4
		return fmt.tprintf("saved x%d %s", n, m.REGISTER_NAMES[n])
	}
	return ""
}

// What a word of a function's frame is, when it is one the prologue
// saved: ra at the top (-4), s0 below it (-8), as gcc lays them out.
@(private = "file")
frame_note :: proc(session: ^Session, frame: Stack_Frame, address: u32, word: u32) -> string {
	if !frame.has_call {
		return ""
	}
	ra_slot := frame.high - 4
	ra_saved, _ := view_read(ra_slot, 4)
	switch {
	case address == ra_slot && word == frame.call.return_address:
		back := strings.trim(symbol_offset_text(session.symbols[:], word), "<>")
		return fmt.tprintf("saved ra: back to %s", back if back != "" else fmt.tprintf("%08x", word))
	case address == ra_slot - 4 && ra_saved == frame.call.return_address && word == frame.call.caller_s0:
		// At -O0 the caller's s0 is its frame pointer (an address just
		// above this frame); optimised code uses s0 for any value it
		// keeps across calls (fib's n at -O1).
		if word >= frame.high && view_in_ram(word - 1, 1) {
			return "saved s0: the caller's frame pointer"
		}
		return "saved s0: the caller's s0 (a value it keeps across calls)"
	}
	return ""
}

@(private = "file")
heading :: proc(table: ^[dynamic]ui.Table_Row, name: string, size: string) {
	colors := ui.palette()
	text := fmt.tprintf("%s   (%s)", name, size)
	append(table, ui.Table_Row{cells = ui.cells({text = text}), color = colors.title, span = true})
}
