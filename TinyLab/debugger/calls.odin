package tinydbg

import m "../machine"

// The stacks the program is using, and on each the calls it is inside
// and the trap frames not yet returned from, for the Stack and Registers
// tabs. Seen as they happen, step by step, so they are right even
// halfway through a function's prologue (where the frame pointer isn't
// set up yet). Prev's replay runs every step again, so it is rebuilt
// with it.
//
//   a call:    jal or jalr with rd = ra (call, jal square): a Call is
//              pushed, with sp at that moment, the top of the new frame
//   a return:  jalr zero,0(ra) (ret) back to the newest call's return
//              address: it is popped
//   a trap:    from kernel mode, its frame goes on the stack in use (a
//              trap inside a handler: one more frame below); from user
//              mode the CPU moves to the kernel stack (sscratch), so a
//              new Stack begins there, its top the frame's end
//   an iret:   the frame at sp is done, on whichever stack has it (a
//              kernel that switches processes returns from another
//              one's frame); a stack entered from user mode ends with it
//
// The stack in use is the newest whose top is above sp (the first,
// RAM's top, always is).

Call :: struct {
	function:       u32, // where it jumped: the function's first instruction
	sp:             u32, // sp at the call: the callee's frame is below it
	return_address: u32, // where ret goes back to (the call + 4)
	caller_s0:      u32, // s0 at the call: the caller's frame pointer
}

Stack :: struct {
	top:       u32, // its top: RAM's end, or the end of the frame of the trap that entered it
	calls:     [dynamic]Call, // oldest first
	traps:     [dynamic]u32, // trap frames on it not yet returned from, oldest first
	from_user: bool, // entered by a trap from user mode: its frame's iret leaves it
}

// Back to one stack, the one the machine starts on (sp at RAM's top).
stacks_reset :: proc(stacks: ^[dynamic]Stack) {
	for &stack in stacks {
		delete(stack.calls)
		delete(stack.traps)
	}
	clear(stacks)
	append(stacks, Stack{top = m.RAM_BASE + u32(len(m.ram))})
}

// The stack sp is on: the newest whose top is above it.
stack_in_use :: proc(stacks: []Stack, sp: u32) -> ^Stack {
	for i := len(stacks) - 1; i > 0; i -= 1 {
		if stacks[i].top >= sp {
			return &stacks[i]
		}
	}
	return &stacks[0]
}

// The newest trap frame not yet returned from, on any stack.
newest_trap_frame :: proc(stacks: []Stack) -> (u32, bool) {
	for i := len(stacks) - 1; i >= 0; i -= 1 {
		if traps := stacks[i].traps[:]; len(traps) > 0 {
			return traps[len(traps) - 1], true
		}
	}
	return 0, false
}

// After a step: `inst` ran at `pc`, in `mode`, with sp `sp` (all as
// they were before it).
stacks_step :: proc(stacks: ^[dynamic]Stack, effect: m.Effect, pc: u32, inst: u32, mode: m.Mode, sp: u32) {
	switch {
	case effect.trapped:
		frame := m.cpu.x[2] // sp = a0 = the frame, after a trap
		if mode == .User {
			stack := Stack{top = frame + m.FRAME_SIZE, from_user = true}
			append(&stack.traps, frame)
			append(stacks, stack)
		} else {
			append(&stack_in_use(stacks[:], sp).traps, frame)
		}
	case effect.returned:
		trap_done(stacks, sp) // iret's frame is at sp
	case effect.fetched:
		calls_step(&stack_in_use(stacks[:], sp).calls, pc, inst)
	}
}

// The frame at `frame` is returned from: off whichever stack has it, and
// that stack too if it was entered from user mode and has no frames left.
@(private = "file")
trap_done :: proc(stacks: ^[dynamic]Stack, frame: u32) {
	for i := len(stacks) - 1; i >= 0; i -= 1 {
		stack := &stacks[i]
		for trap, j in stack.traps {
			if trap != frame {
				continue
			}
			ordered_remove(&stack.traps, j)
			if stack.from_user && len(stack.traps) == 0 {
				delete(stack.calls)
				delete(stack.traps)
				ordered_remove(stacks, i)
			}
			return
		}
	}
}

// A call pushes, a return pops.
@(private = "file")
calls_step :: proc(calls: ^[dynamic]Call, pc: u32, inst: u32) {
	op := m.opcode(inst)
	if (op == m.JAL || op == m.JALR) && m.rd(inst) == 1 {
		append(calls, Call{m.cpu.pc, m.cpu.x[2], pc + 4, m.cpu.x[8]})
		return
	}
	is_ret := op == m.JALR && m.rd(inst) == 0 && m.rs1(inst) == 1
	if is_ret && len(calls) > 0 && m.cpu.pc == calls[len(calls) - 1].return_address {
		pop(calls)
	}
}
