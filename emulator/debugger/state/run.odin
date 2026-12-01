package state

import "core:time"
import rv "../../core"

// Running fast: Run steps the machine straight through the core, without
// the Steps tab's work for each step (timeline_entry_make and the
// preview), so the debugger goes about as fast as the recording core
// (tens of millions of steps a second) instead of a few hundred thousand.
// It stops at a breakpoint, when the program stops or exits, or when the
// user stops it.
//
// The core still records every step, so Prev steps back through the last
// rv.HISTORY_CAPACITY_DEFAULT of them as usual. What a fast run doesn't
// keep is the Steps tab's entry for each step: after it, the timeline
// starts again from the step it stopped at (the steps before count as
// dropped, so step numbers stay right), with a line saying how many ran
// fast, and the "#N" marks of what each step wrote start again.
//
// A breakpoint is an address the pc reaches: with paging on, a virtual
// address (in xv6's kernel the same as its physical one). Run stops
// before running the instruction there, except the first: running from a
// breakpoint steps off it.

// How long one frame runs for, so the window stays responsive.
RUN_FRAME_BUDGET :: 12 * time.Millisecond
// Steps between looks at the clock.
RUN_CHUNK :: 50_000

// Why the last run stopped.
Run_Stop :: enum u8 {
	None, // no run since the last Next, Prev or Reset
	Breakpoint,
	Program, // the program stopped (a trap with no handler) or exited
	User, // Run pressed again (or Esc), or Reset
}

session_has_breakpoint :: proc(session: ^Session, address: u64) -> bool {
	for breakpoint in session.breakpoints {
		if breakpoint == address {
			return true
		}
	}
	return false
}

// Sets a breakpoint at `address`, or clears the one there.
session_toggle_breakpoint :: proc(session: ^Session, address: u64) {
	for breakpoint, index in session.breakpoints {
		if breakpoint == address {
			unordered_remove(&session.breakpoints, index)
			return
		}
	}
	append(&session.breakpoints, address)
}

// Starts a run (the frame loop calls session_run_frame while it lasts).
session_run_start :: proc(session: ^Session) {
	if session.running || session.stopped != nil || session.exited != nil {
		return
	}
	session.running = true
	session.run_steps = 0
	session.run_stop = .None
	session.preview = nil // out of date until the run ends
}

// Runs for about RUN_FRAME_BUDGET; ends the run if it stops.
session_run_frame :: proc(session: ^Session) {
	start := time.tick_now()
	for session.running && time.tick_since(start) < RUN_FRAME_BUDGET {
		session_run_steps(session, RUN_CHUNK)
	}
}

// Runs to the end: until a breakpoint, or the program stops, or
// `max_steps` (0: no limit). For --run-to in a scripted run.
session_run_to_end :: proc(session: ^Session, max_steps: u64 = 0) {
	session_run_start(session)
	for session.running {
		chunk := u64(RUN_CHUNK)
		if max_steps != 0 {
			if session.run_steps >= max_steps {
				session_run_finish(session, .User)
				break
			}
			chunk = min(chunk, max_steps - session.run_steps)
		}
		session_run_steps(session, int(chunk))
	}
}

// Stops a run from outside (Run pressed again, Esc).
session_run_stop :: proc(session: ^Session) {
	if session.running {
		session_run_finish(session, .User)
	}
}

// Up to `count` steps of the run.
@(private = "file")
session_run_steps :: proc(session: ^Session, count: int) {
	machine := &session.machine
	for _ in 0 ..< count {
		// Stop before a breakpoint's instruction, but step off the one
		// the run started at.
		if session.run_steps > 0 && len(session.breakpoints) > 0 && session_has_breakpoint(session, machine.cpu.pc) {
			session_run_finish(session, .Breakpoint)
			return
		}
		if trap, stops := rv.machine_step(machine).?; stops {
			session.stopped = trap // nothing changed: the step isn't counted
			session_run_finish(session, .Program)
			return
		}
		session.run_steps += 1
		if exit_code, exited := rv.machine_host_exit(machine).?; exited {
			session.exited = exit_code
			session_run_finish(session, .Program)
			return
		}
	}
}

// The run is over: the timeline starts again after the steps it ran.
@(private = "file")
session_run_finish :: proc(session: ^Session, why: Run_Stop) {
	session.running = false
	session.run_stop = why
	if session.run_steps > 0 {
		session.timeline_dropped += len(session.timeline) + int(session.run_steps)
		clear(&session.timeline)
		clear(&session.access_trail)
		session.fast_steps = int(session.run_steps)
		last_writes_clear(&session.last_writes)
		session.last_access = {}
		// What the last step changed (a trap with no handler changed
		// nothing, and its record isn't a step's).
		session.last_step = nil
		if session.stopped == nil {
			session.last_step = session.machine.cpu.debug_undo
		}
	}
	session_update_preview(session)
}

// Steps taken since Reset (one at a time or fast).
session_step_count :: proc(session: ^Session) -> int {
	return session.timeline_dropped + len(session.timeline)
}
