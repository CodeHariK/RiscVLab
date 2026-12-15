package tinydbg

import "core:fmt"
import clay "../../emulator/vendor/clay-odin"
import ui "../../emulator/debugger/ui"
import m "../machine"

// The CSRs tab: the mode, then every CSR with its number, value and
// what the value means; the ones the last step changed are highlighted.
//
//   mode       kernel
//   sstatus    100  00000002  SIE=1 SUM=0
//   stvec      105  80000100  traps jump here
//   scause     142  80000005  timer interrupt
//   ...

// The CSRs, in the panel's order: interrupts, traps, paging, the timer.
CSR_ROWS :: [?]u32 {
	m.CSR_SSTATUS,
	m.CSR_SIE,
	m.CSR_SIP,
	m.CSR_STVEC,
	m.CSR_SSCRATCH,
	m.CSR_SCAUSE,
	m.CSR_STVAL,
	m.CSR_SATP,
	m.CSR_TIME,
	m.CSR_TIMEH,
	m.CSR_STIMECMP,
	m.CSR_STIMECMPH,
}

// Every CSR's value now, in CSR_ROWS order.
csr_values :: proc() -> (values: [len(CSR_ROWS)]u32) {
	rows := CSR_ROWS
	for number, i in rows {
		values[i], _ = m.csr_read(number)
	}
	return values
}

csrs :: proc(session: ^Session) {
	colors := ui.palette()
	values := csr_values()
	numbers := CSR_ROWS
	table := make([dynamic]ui.Table_Row, 0, len(numbers) + 1, context.temp_allocator)
	mode := "kernel" if m.cpu.mode == .Kernel else "user"
	append(&table, ui.Table_Row{cells = ui.cells({text = "mode"}, {}, {}, {text = mode}), color = colors.accent})
	for number, i in numbers {
		// time changes every step: that's not worth a highlight.
		changed := session.has_last && values[i] != session.csrs_before[i] && number != m.CSR_TIME && number != m.CSR_TIMEH
		append(&table, ui.Table_Row{
			cells = ui.cells(
				{text = m.csr_name(number)},
				{text = fmt.tprintf("%03x", number), color = colors.text_dim},
				{text = fmt.tprintf("%08x", values[i])},
				{text = csr_meaning(session, number, values[i]), color = colors.text_dim},
			),
			background = colors.changed if changed else ui.COLOR_NONE,
		})
	}
	options := ui.TABLE_LIST
	if box, found := panel_box(.Side); found {
		options.width = box.width - 2 * ui.PANEL_PADDING // the meanings wrap
	}
	ui.table(clay.ID("CsrTable"), table[:], options)
}

// What a CSR's value means, in a few words; "" when there is nothing to
// add.
@(private = "file")
csr_meaning :: proc(session: ^Session, number: u32, value: u32) -> string {
	switch number {
	case m.CSR_SSTATUS:
		return fmt.tprintf("SIE=%d SUM=%d", bit(value, m.SSTATUS_SIE), bit(value, m.SSTATUS_SUM))
	case m.CSR_SIE:
		return fmt.tprintf("STIE=%d SEIE=%d (allowed)", bit(value, m.INTERRUPT_TIMER), bit(value, m.INTERRUPT_DEVICE))
	case m.CSR_SIP:
		return fmt.tprintf("STIP=%d SEIP=%d (pending)", bit(value, m.INTERRUPT_TIMER), bit(value, m.INTERRUPT_DEVICE))
	case m.CSR_STVEC:
		return "traps jump here" if value != 0 else "no handler: a trap stops the machine"
	case m.CSR_SSCRATCH:
		return "the kernel stack, for traps from user mode" if value != 0 else ""
	case m.CSR_SCAUSE:
		return m.cause_name(value) if session.has_cause else ""
	case m.CSR_STVAL:
		return stval_meaning(m.csrs.scause) if session.has_cause else ""
	case m.CSR_SATP:
		if value & m.SATP_MODE == 0 {
			return "paging off"
		}
		return fmt.tprintf("Sv32, top table at %08x", (value & m.SATP_PPN) << 12)
	case m.CSR_TIME:
		return fmt.tprintf("%d steps run", m.cpu.time)
	case m.CSR_STIMECMP:
		compare := m.csrs.stimecmp
		switch {
		case compare == ~u64(0):
			return "no timer (all ones)"
		case m.cpu.time >= compare:
			return "due: STIP is set"
		}
		return fmt.tprintf("fires at %d, in %d steps", compare, compare - m.cpu.time)
	}
	return "" // timeh, stimecmph: the high halves
}

// What stval holds for this cause.
@(private = "file")
stval_meaning :: proc(cause: u32) -> string {
	switch cause {
	case m.CAUSE_MISALIGNED_FETCH:
		return "the jump's target"
	case m.CAUSE_FETCH_ACCESS, m.CAUSE_LOAD_ACCESS, m.CAUSE_STORE_ACCESS:
		return "the address"
	case m.CAUSE_FETCH_PAGE, m.CAUSE_LOAD_PAGE, m.CAUSE_STORE_PAGE:
		return "the virtual address the page table refused"
	case m.CAUSE_ILLEGAL:
		return "the instruction"
	}
	return ""
}

@(private = "file")
bit :: proc(value: u32, mask: u32) -> int {
	return 1 if value & mask != 0 else 0
}
