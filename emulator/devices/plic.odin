package devices

import "core:fmt"
import "core:mem"
import rv "../core"

// The PLIC (platform-level interrupt controller): many devices, one
// interrupt to each hart's mode. Each device has a line into it (a
// "source"); the PLIC picks which one to tell the hart about, and the
// hart's handler asks it which one that was (docs: plic). The layout of
// QEMU's `virt` board (a SiFive PLIC) at rv.PLIC_BASE, for one hart:
//
//   offset                    register     one per
//   0x000000 + 4 * source     priority     source: 0 never interrupts, 1..7
//   0x001000                  pending      a bit per source (read-only)
//   0x002000 + 0x80 * ctx     enable       context: a bit per source
//   0x200000 + 0x1000 * ctx   threshold    context: only priorities above it
//   0x200004 + 0x1000 * ctx   claim / complete
//
// A context is one hart in one mode: 0 is hart 0 in machine mode, 1 hart
// 0 in supervisor mode (xv6's kernel uses 1). Context 0 drives mip.MEIP,
// context 1 mip.SEIP: high while some source is pending, enabled for that
// context, and of a priority above its threshold.
//
// The handler reads claim: the highest-priority such source (the lowest
// number on a tie), or 0 for none; that source is now in service, so it
// stops being pending. When done, it writes the number back (complete);
// if the device still holds its line high, the source is pending again.
// So one interrupt is handled at a time per source, and a device can't
// interrupt its own handler.
//
//   device line high -> pending -> MEIP / SEIP -> trap -> claim (in
//   service, not pending) -> handle the device -> complete
//
// Sources 1..31 (QEMU's virt has more, up to 0x35, for PCI; xv6 uses two:
// 1 the virtio disk, 10 the UART). Only 4-byte accesses, as on the real
// chip; anything else faults. Other offsets read as 0 and ignore writes.

PLIC_SOURCES :: 32 // ids 0..31; 0 means "none" and is never a real source
PLIC_CONTEXTS :: 2 // hart 0's machine mode (0) and supervisor mode (1)
PLIC_PRIORITY_MAX :: u32(7) // 3 bits of priority, as on QEMU

PLIC_PRIORITY :: u64(0x000000)
PLIC_PENDING :: u64(0x001000)
PLIC_ENABLE :: u64(0x002000)
PLIC_ENABLE_STRIDE :: u64(0x80)
PLIC_CONTEXT :: u64(0x200000)
PLIC_CONTEXT_STRIDE :: u64(0x1000)
PLIC_CLAIM :: u64(4) // within a context: threshold at 0, claim / complete at 4

// The sources on QEMU's virt board that this emulator has.
PLIC_SOURCE_VIRTIO :: 1 // the virtio disk
PLIC_SOURCE_UART :: 10

// A device's interrupt line into the PLIC: asked whenever the PLIC
// works out its outputs.
Plic_Source :: struct {
	data: rawptr,
	line: proc(data: rawptr) -> bool,
}

Plic :: struct {
	priority:  [PLIC_SOURCES]u32,
	enable:    [PLIC_CONTEXTS]u32, // bit n: source n
	threshold: [PLIC_CONTEXTS]u32,
	claimed:   u32, // bit n: source n is in service (claimed, not completed)
	sources:   [PLIC_SOURCES]Plic_Source, // the lines, not saved
}

// What undo keeps: everything but the lines, with the priorities packed
// 4 bits each so it fits in a Device_State.
@(private = "file")
Plic_Saved :: struct {
	priority:  [PLIC_SOURCES / 2]u8,
	enable:    [PLIC_CONTEXTS]u32,
	claimed:   u32,
	threshold: [PLIC_CONTEXTS]u8,
}
#assert(size_of(Plic_Saved) <= rv.DEVICE_STATE_SIZE)

// Creates the PLIC at rv.PLIC_BASE and attaches it to the bus (which frees
// it in bus_destroy). nil if the bus has no room.
plic_attach :: proc(bus: ^rv.Bus) -> ^Plic {
	plic := new(Plic)
	device := rv.Device {
		name       = "plic",
		base       = rv.PLIC_BASE,
		size       = rv.PLIC_SIZE,
		data       = plic,
		load       = plic_load,
		peek       = plic_peek,
		store      = plic_store,
		interrupts = plic_interrupts,
		save       = plic_save,
		restore    = plic_restore,
		destroy    = plic_destroy,
	}
	if !rv.bus_attach(bus, device) {
		free(plic)
		return nil
	}
	return plic
}

// Wires a device's interrupt line to source `id`.
plic_connect :: proc(plic: ^Plic, id: int, data: rawptr, line: proc(data: rawptr) -> bool) {
	plic.sources[id] = {data, line}
}

// The UART's line to source 10, as on QEMU's virt board.
plic_connect_uart :: proc(plic: ^Plic, uart: ^Uart) {
	plic_connect(plic, PLIC_SOURCE_UART, uart, proc(data: rawptr) -> bool {
		return uart_interrupt((^Uart)(data))
	})
}

// The name of the register at `offset`, for the debugger: "priority[10]",
// "pending", "enable[1]", "threshold[1]", and "claim[1]" (a load) or
// "complete[1]" (a store); "" between the registers. The number in
// brackets is the source, or the context.
plic_register_name :: proc(offset: u64, writing: bool) -> string {
	switch {
	case offset < PLIC_PENDING:
		if offset % 4 == 0 && offset / 4 > 0 && offset / 4 < PLIC_SOURCES {
			return fmt.tprintf("priority[%d]", offset / 4)
		}
	case offset == PLIC_PENDING:
		return "pending"
	case offset >= PLIC_ENABLE && offset < PLIC_ENABLE + PLIC_ENABLE_STRIDE * PLIC_CONTEXTS:
		if (offset - PLIC_ENABLE) % PLIC_ENABLE_STRIDE == 0 {
			return fmt.tprintf("enable[%d]", (offset - PLIC_ENABLE) / PLIC_ENABLE_STRIDE)
		}
	case:
		if context_id, register, in_context := plic_context_register(offset); in_context {
			switch register {
			case 0:
				return fmt.tprintf("threshold[%d]", context_id)
			case PLIC_CLAIM:
				return fmt.tprintf("%s[%d]", "complete" if writing else "claim", context_id)
			}
		}
	}
	return ""
}

// The name of the device on source `id` ("uart"), or "" if none is wired.
plic_source_name :: proc(id: int) -> string {
	switch id {
	case PLIC_SOURCE_UART:
		return "uart"
	case PLIC_SOURCE_VIRTIO:
		return "virtio"
	}
	return ""
}

// The virtio disk's line to source 1, as on QEMU's virt board.
plic_connect_virtio :: proc(plic: ^Plic, virtio: ^Virtio) {
	plic_connect(plic, PLIC_SOURCE_VIRTIO, virtio, proc(data: rawptr) -> bool {
		return virtio_interrupt((^Virtio)(data))
	})
}

// Source `id`'s device holds its line high.
plic_line :: proc(plic: ^Plic, id: int) -> bool {
	source := plic.sources[id]
	return source.line != nil && source.line(source.data)
}

// Source `id` is pending: its line is high and it isn't in service.
plic_pending :: proc(plic: ^Plic, id: int) -> bool {
	return plic_line(plic, id) && plic.claimed & (u32(1) << uint(id)) == 0
}

// The source context `context` would be told about, and claim would
// return: pending, enabled for it, priority above its threshold, the
// highest such priority (the lowest id on a tie). 0 for none.
plic_best :: proc(plic: ^Plic, context_id: int) -> int {
	best, best_priority := 0, plic.threshold[context_id]
	for id in 1 ..< PLIC_SOURCES {
		priority := plic.priority[id]
		if priority > best_priority && plic.enable[context_id] & (u32(1) << uint(id)) != 0 && plic_pending(plic, id) {
			best, best_priority = id, priority
		}
	}
	return best
}

// MEIP for context 0, SEIP for context 1. Only a load or store (to a
// device, or this) changes them: no time.
@(private = "file")
plic_interrupts :: proc(data: rawptr, now: u64) -> (lines: u64, changes_at: u64) {
	plic := (^Plic)(data)
	if plic_best(plic, 0) != 0 {
		lines |= rv.MIP_MEIP
	}
	if plic_best(plic, 1) != 0 {
		lines |= rv.MIP_SEIP
	}
	return lines, max(u64)
}

// Which context's register `offset` is in, and which (threshold 0, claim
// 4). ok = false outside the contexts.
@(private = "file")
plic_context_register :: proc(offset: u64) -> (context_id: int, register: u64, ok: bool) {
	if offset < PLIC_CONTEXT {
		return 0, 0, false
	}
	context_id = int((offset - PLIC_CONTEXT) / PLIC_CONTEXT_STRIDE)
	return context_id, (offset - PLIC_CONTEXT) % PLIC_CONTEXT_STRIDE, context_id < PLIC_CONTEXTS
}

// A load, without its side effect: reading claim here claims nothing (for
// the debugger).
@(private = "file")
plic_peek :: proc(data: rawptr, offset: u64, size: u64, _: u64) -> (value: u64, ok: bool) {
	if size != 4 {
		return 0, false
	}
	plic := (^Plic)(data)
	switch {
	case offset < PLIC_PENDING:
		id := offset / 4
		if id < PLIC_SOURCES {
			return u64(plic.priority[id]), true
		}
	case offset == PLIC_PENDING:
		pending: u32
		for id in 1 ..< PLIC_SOURCES {
			if plic_pending(plic, id) {
				pending |= u32(1) << uint(id)
			}
		}
		return u64(pending), true
	case offset >= PLIC_ENABLE && offset < PLIC_ENABLE + PLIC_ENABLE_STRIDE * PLIC_CONTEXTS:
		// Only the first word of each context's enables: sources 0..31.
		if (offset - PLIC_ENABLE) % PLIC_ENABLE_STRIDE == 0 {
			return u64(plic.enable[(offset - PLIC_ENABLE) / PLIC_ENABLE_STRIDE]), true
		}
	case:
		if context_id, register, in_context := plic_context_register(offset); in_context {
			switch register {
			case 0:
				return u64(plic.threshold[context_id]), true
			case PLIC_CLAIM:
				return u64(plic_best(plic, context_id)), true
			}
		}
	}
	return 0, true
}

// A program's load: reading claim takes the source it names into
// service.
@(private = "file")
plic_load :: proc(data: rawptr, offset: u64, size: u64, now: u64) -> (value: u64, ok: bool) {
	value = plic_peek(data, offset, size, now) or_return
	if _, register, in_context := plic_context_register(offset); in_context && register == PLIC_CLAIM && value != 0 {
		(^Plic)(data).claimed |= u32(1) << uint(value)
	}
	return value, true
}

@(private = "file")
plic_store :: proc(data: rawptr, offset: u64, size: u64, value: u64, _: u64) -> (ok: bool) {
	if size != 4 {
		return false
	}
	plic := (^Plic)(data)
	switch {
	case offset < PLIC_PENDING:
		// Priorities keep 3 bits (WARL); source 0's is always 0.
		id := offset / 4
		if id > 0 && id < PLIC_SOURCES {
			plic.priority[id] = u32(value) & PLIC_PRIORITY_MAX
		}
	case offset >= PLIC_ENABLE && offset < PLIC_ENABLE + PLIC_ENABLE_STRIDE * PLIC_CONTEXTS:
		if (offset - PLIC_ENABLE) % PLIC_ENABLE_STRIDE == 0 {
			plic.enable[(offset - PLIC_ENABLE) / PLIC_ENABLE_STRIDE] = u32(value) & ~u32(1) // no source 0
		}
	case:
		if context_id, register, in_context := plic_context_register(offset); in_context {
			switch register {
			case 0:
				plic.threshold[context_id] = u32(value) & PLIC_PRIORITY_MAX
			case PLIC_CLAIM:
				// Complete: the source leaves service. Ignored unless it is
				// enabled for this context, as the spec says.
				id := value
				if id > 0 && id < PLIC_SOURCES && plic.enable[context_id] & (u32(1) << uint(id)) != 0 {
					plic.claimed &= ~(u32(1) << uint(id))
				}
			}
		}
	}
	return true // pending and the empty offsets ignore writes
}

@(private = "file")
plic_save :: proc(data: rawptr) -> rv.Device_State {
	plic := (^Plic)(data)
	saved := Plic_Saved {
		enable  = plic.enable,
		claimed = plic.claimed,
	}
	for id in 0 ..< PLIC_SOURCES {
		saved.priority[id / 2] |= u8(plic.priority[id]) << uint(4 * (id % 2))
	}
	for context_id in 0 ..< PLIC_CONTEXTS {
		saved.threshold[context_id] = u8(plic.threshold[context_id])
	}
	state: rv.Device_State
	mem.copy(&state, &saved, size_of(saved))
	return state
}

@(private = "file")
plic_restore :: proc(data: rawptr, state: rv.Device_State) {
	plic := (^Plic)(data)
	saved: Plic_Saved
	state := state
	mem.copy(&saved, &state, size_of(saved))
	plic.enable = saved.enable
	plic.claimed = saved.claimed
	for id in 0 ..< PLIC_SOURCES {
		plic.priority[id] = u32(saved.priority[id / 2] >> uint(4 * (id % 2))) & 0xF
	}
	for context_id in 0 ..< PLIC_CONTEXTS {
		plic.threshold[context_id] = u32(saved.threshold[context_id])
	}
}

@(private = "file")
plic_destroy :: proc(data: rawptr) {
	free((^Plic)(data))
}
