package rv_unit_tests

import "core:testing"
import rv "../core"
import devices "../devices"

// Unit tests for the UART (devices/uart.odin) and devices on the bus
// (core/bus.odin): registers, input and output, and undo.
//
// Most tests use machine_load / machine_store: accesses from outside the
// program, the way the debugger reads memory. They go through the bus
// and the device exactly as a program's lb / sb would, but they aren't
// instructions, so nothing is recorded for undo. The two undo tests run
// a real instruction instead, because only a step makes an undo record.

// The UART's registers used here, by address. Each is one byte
// (docs: uart).
THR :: rv.UART_BASE + 0 // THR (send) when storing; RBR (receive) when loading
LSR :: rv.UART_BASE + 5 // line status: bit 0 data ready, bit 5 ready to send
LCR :: rv.UART_BASE + 3 // line control: byte format, and DLAB in bit 7
IER :: rv.UART_BASE + 1 // interrupt enable: bit 0 received data, bit 1 THR empty
ISR :: rv.UART_BASE + 2 // interrupt status (read): 0x04 received, 0x02 THR empty, 0x01 none

// A machine with a UART and room for a few undo records. Also returns the
// UART itself, so a test can look at `output` and give it `input`.
@(private = "file")
machine_with_uart :: proc() -> (rv.Machine, ^devices.Uart) {
	machine := rv.machine_create(64 * 1024, 16)
	uart := devices.uart_attach(&machine.bus)
	return machine, uart
}

@(test)
storing_to_thr_sends_a_byte :: proc(t: ^testing.T) {
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	// A byte stored to THR is sent at once: there is no wire here, so it
	// goes straight into `output` (what the Console tab shows).
	testing.expect(t, rv.machine_store(&machine, THR, 1, 'H'))
	testing.expect(t, rv.machine_store(&machine, THR, 1, 'i'))
	testing.expect_value(t, string(uart.output[:]), "Hi")
}

@(test)
lsr_says_ready_and_data_waiting :: proc(t: ^testing.T) {
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	// Nothing received yet: bits 5 (THRE, ready for a byte) and 6 (TEMT,
	// nothing left to send) are always 1, since sending is instant; bit 0
	// (DR, data ready) is 0.
	status, _ := rv.machine_load(&machine, LSR, 1)
	testing.expect_value(t, status, 0x60)
	// A byte arrives (as if typed): DR turns on.
	devices.uart_input(uart, {'x'})
	status, _ = rv.machine_load(&machine, LSR, 1)
	testing.expect_value(t, status, 0x61)
}

@(test)
reading_rbr_takes_the_byte_but_peeking_doesnt :: proc(t: ^testing.T) {
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	devices.uart_input(uart, {'a', 'b'})
	rv.machine_load(&machine, LSR, 1) // the program listens: the bytes arrive
	// A peek (the debugger looking) shows the next byte without taking it.
	peeked, _ := rv.machine_peek(&machine, THR, 1)
	testing.expect_value(t, peeked, 'a')
	// A load (a program reading RBR) takes it: each load gets the next
	// byte, and once none are left RBR reads 0 (LSR's DR bit says so).
	first, _ := rv.machine_load(&machine, THR, 1)
	second, _ := rv.machine_load(&machine, THR, 1)
	empty, _ := rv.machine_load(&machine, THR, 1)
	testing.expect_value(t, first, 'a')
	testing.expect_value(t, second, 'b')
	testing.expect_value(t, empty, 0)
}

@(test)
dlab_switches_offsets_0_and_1_to_the_divisor :: proc(t: ^testing.T) {
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	// With DLAB (LCR bit 7) set, offset 0 is the divisor's low byte, not
	// THR: the 3 sets the baud rate and must not be sent (lesson 20).
	rv.machine_store(&machine, LCR, 1, 0x80) // DLAB on
	rv.machine_store(&machine, THR, 1, 0x03) // divisor low, not a byte sent
	rv.machine_store(&machine, LCR, 1, 0x03) // DLAB off, 8 bits
	testing.expect_value(t, len(uart.output), 0) // nothing was sent
	testing.expect_value(t, uart.registers.divisor_low, 3)
}

@(test)
only_byte_accesses :: proc(t: ^testing.T) {
	machine, _ := machine_with_uart()
	defer rv.machine_destroy(&machine)
	// The UART's registers are bytes: a 4-byte load or a 2-byte store
	// fails (ok = false), which a program would see as an access fault.
	_, loaded := rv.machine_load(&machine, THR, 4)
	testing.expect(t, !loaded)
	testing.expect(t, !rv.machine_store(&machine, THR, 2, 0))
	// The debugger can still look at 4 registers at once: bus_peek falls
	// back to peeking a byte at a time.
	_, peeked := rv.machine_peek(&machine, rv.UART_BASE, 4)
	testing.expect(t, peeked)
}

@(test)
undo_takes_a_sent_byte_back :: proc(t: ^testing.T) {
	// A real instruction, so the step makes an undo record:
	// sb t0, 0(s0), with s0 = the UART and t0 = 'H'.
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	SB_T0_0_S0 :: u32(0x0054_0023)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(SB_T0_0_S0))
	machine.cpu.pc = rv.RAM_BASE
	machine.cpu.regs[8] = rv.UART_BASE // s0
	machine.cpu.regs[5] = 'H' // t0

	testing.expect(t, rv.machine_step(&machine) == nil) // the sb runs
	testing.expect_value(t, string(uart.output[:]), "H")
	// Stepping back restores the UART's saved state (uart_restore), which
	// takes the byte back off `output`: not sent twice, not left behind.
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect_value(t, len(uart.output), 0)
}

@(test)
undo_gives_a_read_byte_back :: proc(t: ^testing.T) {
	// lbu t1, 0(s0) reads RBR, taking the byte; stepping back makes it
	// unread again.
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	LBU_T1_0_S0 :: u32(0x0004_4303)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(LBU_T1_0_S0))
	machine.cpu.pc = rv.RAM_BASE
	machine.cpu.regs[8] = rv.UART_BASE // s0
	devices.uart_input(uart, {'k'})
	rv.machine_load(&machine, LSR, 1) // the program listens: 'k' arrives

	testing.expect(t, rv.machine_step(&machine) == nil) // the lbu runs
	testing.expect_value(t, machine.cpu.regs[6], 'k') // t1
	testing.expect_value(t, uart.input_read, 1) // 'k' was taken
	// Back: the UART's read position goes back (its saved state), and t1
	// gets its old value (the register undo).
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect_value(t, uart.input_read, 0)
	testing.expect_value(t, machine.cpu.regs[6], 0)
}

@(test)
instructions_are_not_fetched_from_a_device :: proc(t: ^testing.T) {
	machine, _ := machine_with_uart()
	defer rv.machine_destroy(&machine)
	// Running "code" at the UART's address would read its registers, with
	// side effects (taking a received byte). bus_fetch_instruction reads
	// RAM only, so this is an Instruction_Access_Fault. No handler is set
	// (mtvec = 0), so the step returns the trap.
	machine.cpu.pc = rv.UART_BASE
	trap, trapped := rv.machine_step(&machine).?
	testing.expect(t, trapped)
	testing.expect_value(t, trap.cause, rv.Trap_Cause.Instruction_Access_Fault)
}

@(test)
devices_cannot_overlap :: proc(t: ^testing.T) {
	machine, _ := machine_with_uart()
	defer rv.machine_destroy(&machine)
	// A second UART would claim the same addresses: bus_attach refuses
	// it, and uart_attach returns nil.
	testing.expect(t, devices.uart_attach(&machine.bus) == nil)
}

// ------------------------------------------------------------ interrupts

@(test)
no_interrupt_until_one_is_enabled :: proc(t: ^testing.T) {
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	// A byte waiting and THR empty, but IER = 0: nothing to report.
	devices.uart_input(uart, {'x'})
	isr, _ := rv.machine_load(&machine, ISR, 1)
	testing.expect_value(t, isr, 0x01)
	testing.expect(t, !devices.uart_interrupt(uart))
}

@(test)
a_received_byte_interrupts_until_it_is_read :: proc(t: ^testing.T) {
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	rv.machine_store(&machine, IER, 1, 0x01) // received data only
	testing.expect(t, !devices.uart_interrupt(uart)) // nothing received yet

	devices.uart_input(uart, {'h', 'i'})
	isr, _ := rv.machine_load(&machine, ISR, 1)
	testing.expect_value(t, isr, 0x04) // received data
	testing.expect(t, devices.uart_interrupt(uart))
	// Reading ISR doesn't end it; reading RBR until it's empty does.
	rv.machine_load(&machine, THR, 1) // 'h'
	testing.expect(t, devices.uart_interrupt(uart)) // 'i' still waits
	rv.machine_load(&machine, THR, 1) // 'i'
	testing.expect(t, !devices.uart_interrupt(uart))
	isr, _ = rv.machine_load(&machine, ISR, 1)
	testing.expect_value(t, isr, 0x01)
}

@(test)
thr_empty_interrupts_once_per_byte :: proc(t: ^testing.T) {
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	// Turning the THR-empty interrupt on while THR is empty raises it.
	rv.machine_store(&machine, IER, 1, 0x02)
	testing.expect(t, devices.uart_interrupt(uart))
	// Peeking (the debugger) leaves it; reading ISR, which names it, ends it.
	peeked, _ := rv.bus_peek(&machine.bus, ISR, 1, 0)
	testing.expect_value(t, peeked, 0x02)
	isr, _ := rv.machine_load(&machine, ISR, 1)
	testing.expect_value(t, isr, 0x02)
	testing.expect(t, !devices.uart_interrupt(uart))
	// Sending a byte empties THR again at once: ready for the next one.
	rv.machine_store(&machine, THR, 1, 'A')
	testing.expect(t, devices.uart_interrupt(uart))
	isr, _ = rv.machine_load(&machine, ISR, 1)
	testing.expect_value(t, isr, 0x02)
}

@(test)
received_data_comes_before_thr_empty :: proc(t: ^testing.T) {
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	rv.machine_store(&machine, IER, 1, 0x03) // both; THR empty is now pending
	devices.uart_input(uart, {'k'})
	// Both pending: ISR names received data, and reading it doesn't end
	// the THR-empty one, which wasn't named.
	isr, _ := rv.machine_load(&machine, ISR, 1)
	testing.expect_value(t, isr, 0x04)
	isr, _ = rv.machine_load(&machine, ISR, 1)
	testing.expect_value(t, isr, 0x04)
	rv.machine_load(&machine, THR, 1) // take 'k'
	isr, _ = rv.machine_load(&machine, ISR, 1)
	testing.expect_value(t, isr, 0x02) // now THR empty, still there
}

@(test)
undo_brings_back_a_handled_interrupt :: proc(t: ^testing.T) {
	// lbu t1, 2(s0) reads ISR, ending the THR-empty interrupt; stepping
	// back makes it pending again (the UART's saved registers hold it).
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	LBU_T1_2_S0 :: u32(0x0024_4303)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(LBU_T1_2_S0))
	machine.cpu.pc = rv.RAM_BASE
	machine.cpu.regs[8] = rv.UART_BASE // s0
	rv.machine_store(&machine, IER, 1, 0x02)

	testing.expect(t, rv.machine_step(&machine) == nil) // the lbu runs
	testing.expect_value(t, machine.cpu.regs[6], 0x02) // t1: THR empty
	testing.expect(t, !devices.uart_interrupt(uart))
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect(t, devices.uart_interrupt(uart))
}


// ------------------------------------------------------------ typed input

@(test)
typed_bytes_wait_until_the_program_listens :: proc(t: ^testing.T) {
	// Bytes given before the program starts (rvemu --input) are still
	// being typed: a driver's first FIFO clear doesn't drop them, and they
	// arrive when it turns on the received-data interrupt, as xv6's
	// uartinit does.
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	devices.uart_input(uart, {'l', 's'})
	peeked, _ := rv.machine_peek(&machine, LSR, 1)
	testing.expect_value(t, peeked, 0x60) // DR = 0: nothing arrived
	waiting, typed := devices.uart_waiting(uart)
	testing.expect_value(t, waiting, 0)
	testing.expect_value(t, typed, 2)
	rv.machine_store(&machine, ISR, 1, 0x07) // FCR: FIFOs on, both cleared
	rv.machine_store(&machine, IER, 1, 0x01) // listening: they arrive
	testing.expect(t, devices.uart_interrupt(uart))
	first, _ := rv.machine_load(&machine, THR, 1)
	testing.expect_value(t, first, 'l')
	// Typed while listening: arrives at once.
	devices.uart_input(uart, {'\n'})
	waiting, typed = devices.uart_waiting(uart)
	testing.expect_value(t, waiting, 2) // 's', '\n'
	testing.expect_value(t, typed, 0)
}

@(test)
a_polling_program_listens_by_reading_lsr :: proc(t: ^testing.T) {
	// No interrupts: the first LSR read is the program listening. That
	// read shows the line as it was (DR = 0); the next one sees the byte.
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	devices.uart_input(uart, {'x'})
	status, _ := rv.machine_load(&machine, LSR, 1)
	testing.expect_value(t, status, 0x60)
	status, _ = rv.machine_load(&machine, LSR, 1)
	testing.expect_value(t, status, 0x61)
	// Once listening, a FIFO clear drops what arrived.
	rv.machine_store(&machine, ISR, 1, 0x03)
	status, _ = rv.machine_load(&machine, LSR, 1)
	testing.expect_value(t, status, 0x60)
}

@(test)
undo_stops_listening_again :: proc(t: ^testing.T) {
	// lbu t1, 5(s0) reads LSR: listening. Stepping back puts the bytes
	// back to "still typed".
	machine, uart := machine_with_uart()
	defer rv.machine_destroy(&machine)
	LBU_T1_5_S0 :: u32(0x0054_4303)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(LBU_T1_5_S0))
	machine.cpu.pc = rv.RAM_BASE
	machine.cpu.regs[8] = rv.UART_BASE // s0
	devices.uart_input(uart, {'k'})
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect(t, uart.registers.listening)
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect(t, !uart.registers.listening)
}
