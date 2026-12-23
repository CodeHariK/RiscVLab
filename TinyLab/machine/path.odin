package machine

import "base:runtime"

// The step's path through the emulator: which of its functions the last
// step went through, in call order, with the file and line of each, so
// the debugger's Path tab can show where in this code an instruction is
// handled (RiscVLab's core/step_path.odin, cut down):
//
//   cpu_step              machine/cpu.odin:89
//     interrupt_to_take   machine/interrupts.odin:59
//     execute             machine/cpu.odin:125
//       exec_system       machine/rv32i.odin:212
//         exec_iret       machine/trap.odin:124
//
// Each function on the way records itself with path_push at its top.
// Only the functions a reader would open are recorded (Stage), not every
// helper. It is recorded as the step runs, not kept as a table
// "instruction -> functions", so it can't go stale when a function is
// renamed or moved; and a debug build checks each push against STAGES
// (the function it names, the file, the caller), so the table can't
// either. Only the debugger records (path_recording): tinyemu doesn't
// pay for it.

Stage :: enum u8 {
	Cpu_Step,
	Interrupt_To_Take,
	Execute,
	Exec_Op_Imm,
	Exec_Op,
	Exec_Muldiv,
	Exec_Load,
	Exec_Store,
	Bus_Load,
	Bus_Store,
	Intc_Load,
	Intc_Store,
	Uart_Load,
	Uart_Store,
	Disk_Load,
	Disk_Store,
	Disk_Tick,
	Exec_Jal,
	Exec_Jalr,
	Exec_Branch,
	Exec_System,
	Exec_Csr,
	Exec_Iret,
	Exec_Wfi,
	Exec_Sfence_Vma,
	Trap_Cause,
	Take_Trap,
}

// A stage's function, its file, and the function that calls it (for the
// debugger to draw the path as a tree of calls; cpu_step, the root, names
// itself).
Stage_Info :: struct {
	procedure: string,
	file:      string,
	parent:    Stage,
}

STAGES := [Stage]Stage_Info {
	.Cpu_Step          = {"cpu_step", "machine/cpu.odin", .Cpu_Step},
	.Interrupt_To_Take = {"interrupt_to_take", "machine/interrupts.odin", .Cpu_Step},
	.Execute           = {"execute", "machine/cpu.odin", .Cpu_Step},
	.Exec_Op_Imm       = {"exec_op_imm", "machine/rv32i.odin", .Execute},
	.Exec_Op           = {"exec_op", "machine/rv32i.odin", .Execute},
	.Exec_Muldiv       = {"exec_muldiv", "machine/rv32m.odin", .Exec_Op},
	.Exec_Load         = {"exec_load", "machine/rv32i.odin", .Execute},
	.Exec_Store        = {"exec_store", "machine/rv32i.odin", .Execute},
	.Bus_Load          = {"bus_load", "machine/bus.odin", .Exec_Load},
	.Bus_Store         = {"bus_store", "machine/bus.odin", .Exec_Store},
	.Intc_Load         = {"intc_load", "machine/interrupt_controller.odin", .Bus_Load},
	.Intc_Store        = {"intc_store", "machine/interrupt_controller.odin", .Bus_Store},
	.Uart_Load         = {"uart_load", "machine/uart.odin", .Bus_Load},
	.Uart_Store        = {"uart_store", "machine/uart.odin", .Bus_Store},
	.Disk_Load         = {"disk_load", "machine/disk.odin", .Bus_Load},
	.Disk_Store        = {"disk_store", "machine/disk.odin", .Bus_Store},
	.Disk_Tick         = {"disk_tick", "machine/disk.odin", .Cpu_Step},
	.Exec_Jal          = {"exec_jal", "machine/rv32i.odin", .Execute},
	.Exec_Jalr         = {"exec_jalr", "machine/rv32i.odin", .Execute},
	.Exec_Branch       = {"exec_branch", "machine/rv32i.odin", .Execute},
	.Exec_System       = {"exec_system", "machine/rv32i.odin", .Execute},
	.Exec_Csr          = {"exec_csr", "machine/csr.odin", .Exec_System},
	.Exec_Iret         = {"exec_iret", "machine/trap.odin", .Exec_System},
	.Exec_Wfi          = {"exec_wfi", "machine/interrupts.odin", .Exec_System},
	.Exec_Sfence_Vma   = {"exec_sfence_vma", "machine/paging.odin", .Exec_System},
	.Trap_Cause        = {"trap_cause", "machine/trap.odin", .Cpu_Step},
	.Take_Trap         = {"take_trap", "machine/trap.odin", .Cpu_Step},
}

// The longest path is 7 (a load from the UART: cpu_step,
// interrupt_to_take, execute, exec_load, bus_load, uart_load; a trap
// adds trap_cause and take_trap); 10 leaves room.
PATH_MAX :: 10

Path :: struct {
	stages: [PATH_MAX]Stage,
	lines:  [PATH_MAX]u16, // where each function's path_push is
	count:  u8,
}

// Set by the debugger: record each step's path in effect.path.
path_recording: bool

// Records that the step reached `stage`: called at the top of the
// function `stage` names. cpu_step starts each step with an empty path
// (effect = {}).
path_push :: #force_inline proc(stage: Stage, location := #caller_location) {
	if !path_recording {
		return
	}
	when ODIN_DEBUG {
		path_check(stage, location)
	}
	path := &effect.path
	if int(path.count) < PATH_MAX {
		path.stages[path.count] = stage
		path.lines[path.count] = u16(location.line)
		path.count += 1
	}
}

// Debug builds: the push for `stage` must come from the function and
// file STAGES gives for it, after its caller's, so a renamed, moved or
// newly called function stops the debugger here instead of showing a
// stale name or a wrong tree.
@(private = "file")
path_check :: proc(stage: Stage, location: runtime.Source_Code_Location) {
	info := STAGES[stage]
	has_parent := stage == .Cpu_Step
	for earlier in effect.path.stages[:effect.path.count] {
		has_parent ||= earlier == info.parent
	}
	assert(has_parent, "path_push: STAGES names the wrong caller for this stage")
	assert(location.procedure == info.procedure, "path_push: the stage doesn't name the function it is pushed from")
	file := location.file_path
	assert(len(file) >= len(info.file) && file[len(file) - len(info.file):] == info.file, "path_push: STAGES has the wrong file for this stage")
}
