package tinydbg

import m "../machine"

// The calls the program is inside, for the Stack tab: seen as they
// happen, step by step, so they are right even halfway through a
// function's prologue (where the frame pointer isn't set up yet).
//
//   a call:   jal or jalr with rd = ra (call, jal square): a Call is
//             pushed, with sp at that moment, the top of the new frame
//   a return: jalr zero,0(ra) (ret) back to the newest call's return
//             address: it is popped
//
// Prev's replay runs every step again, so the list is rebuilt with it.

Call :: struct {
	function:       u32, // where it jumped: the function's first instruction
	sp:             u32, // sp at the call: the callee's frame is below it
	return_address: u32, // where ret goes back to (the call + 4)
	caller_s0:      u32, // s0 at the call: the caller's frame pointer
}

// After a step that ran `inst` at `pc` (and didn't trap): a call pushes,
// a return pops.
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
