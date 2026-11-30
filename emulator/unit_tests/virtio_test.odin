package rv_unit_tests

import "core:testing"
import rv "../core"
import devices "../devices"

// Unit tests for the virtio disk's registers (devices/virtio.odin): who
// it says it is, the setup handshake xv6 does (status bits, features,
// queue 0), reset, access sizes and undo. Requests come later.

@(private = "file")
reg :: proc(offset: u64) -> u64 {return rv.VIRTIO_BASE + offset}

// A machine with a virtio device; `sectors` 512-byte sectors of disk (0:
// no disk).
@(private = "file")
machine_with_virtio :: proc(sectors: int) -> (rv.Machine, ^devices.Virtio) {
	machine := rv.machine_create(64 * 1024, 16)
	image := make([]u8, sectors * 512, context.temp_allocator)
	virtio := devices.virtio_attach(&machine.bus, image)
	return machine, virtio
}

@(private = "file")
read32 :: proc(machine: ^rv.Machine, offset: u64) -> u64 {
	value, _ := rv.machine_load(machine, reg(offset), 4)
	return value
}

@(private = "file")
write32 :: proc(machine: ^rv.Machine, offset: u64, value: u64) {
	rv.machine_store(machine, reg(offset), 4, value)
}

@(test)
it_says_what_it_is :: proc(t: ^testing.T) {
	// With a disk: a virtio block device, version 2, from "QEMU".
	machine, _ := machine_with_virtio(8)
	defer rv.machine_destroy(&machine)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_MAGIC), 0x7472_6976) // "virt"
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_VERSION), 2)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_DEVICE_ID), 2)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_VENDOR_ID), 0x554d_4551)
	// The capacity, in sectors: the whole 8 bytes, or its low half alone.
	capacity, _ := rv.machine_load(&machine, reg(devices.VIRTIO_MMIO_CONFIG), 8)
	testing.expect_value(t, capacity, 8)
	low := read32(&machine, devices.VIRTIO_MMIO_CONFIG)
	testing.expect_value(t, low, 8)

	// Without one: device ID 0, "nothing here", as QEMU's empty slots.
	machine2, _ := machine_with_virtio(0)
	defer rv.machine_destroy(&machine2)
	testing.expect_value(t, read32(&machine2, devices.VIRTIO_MMIO_DEVICE_ID), 0)
	testing.expect_value(t, read32(&machine2, devices.VIRTIO_MMIO_QUEUE_NUM_MAX), 0)
}

@(test)
the_setup_xv6_does :: proc(t: ^testing.T) {
	machine, virtio := machine_with_virtio(8)
	defer rv.machine_destroy(&machine)
	// Reset, then the status steps one by one.
	write32(&machine, devices.VIRTIO_MMIO_STATUS, 0)
	status := u64(devices.VIRTIO_STATUS_ACKNOWLEDGE)
	write32(&machine, devices.VIRTIO_MMIO_STATUS, status)
	status |= u64(devices.VIRTIO_STATUS_DRIVER)
	write32(&machine, devices.VIRTIO_MMIO_STATUS, status)

	// Features: word 0 offers nothing optional, word 1 VERSION_1 (bit 32).
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_DEVICE_FEATURES), 0)
	write32(&machine, devices.VIRTIO_MMIO_DEVICE_FEATURES_SEL, 1)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_DEVICE_FEATURES), 1)
	// xv6 asks for none of word 0 (it clears the ones it doesn't want):
	// FEATURES_OK sticks.
	write32(&machine, devices.VIRTIO_MMIO_DRIVER_FEATURES, 0)
	status |= u64(devices.VIRTIO_STATUS_FEATURES_OK)
	write32(&machine, devices.VIRTIO_MMIO_STATUS, status)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_STATUS), status)

	// Queue 0: not ready yet, up to 8 entries; size 8, the three
	// addresses (low and high halves), ready.
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_SEL, 0)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_QUEUE_READY), 0)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_QUEUE_NUM_MAX), 8)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_NUM, 8)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_DESC_LOW, 0x8000_1000)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_DESC_HIGH, 0)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_DRIVER_LOW, 0x8000_2000)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_DEVICE_LOW, 0x8000_3000)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_READY, 1)
	status |= u64(devices.VIRTIO_STATUS_DRIVER_OK)
	write32(&machine, devices.VIRTIO_MMIO_STATUS, status)

	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_QUEUE_READY), 1)
	testing.expect_value(t, virtio.registers.queue_num, 8)
	testing.expect_value(t, virtio.registers.queue_desc, 0x8000_1000)
	testing.expect_value(t, virtio.registers.queue_driver, 0x8000_2000)
	testing.expect_value(t, virtio.registers.queue_device, 0x8000_3000)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_STATUS), 15) // all four steps

	// Status 0 resets it all: the queue is forgotten.
	write32(&machine, devices.VIRTIO_MMIO_STATUS, 0)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_QUEUE_READY), 0)
	testing.expect_value(t, virtio.registers.queue_desc, 0)
}

@(test)
features_it_doesnt_offer_are_refused :: proc(t: ^testing.T) {
	machine, _ := machine_with_virtio(8)
	defer rv.machine_destroy(&machine)
	// Bit 5 is VIRTIO_BLK_F_RO (read-only), which isn't offered: the
	// device won't confirm FEATURES_OK, and a driver reading it back
	// knows to give up.
	write32(&machine, devices.VIRTIO_MMIO_DRIVER_FEATURES, 1 << 5)
	write32(&machine, devices.VIRTIO_MMIO_STATUS, 1 | 2 | 8)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_STATUS), 1 | 2)
}

@(test)
only_queue_0_exists :: proc(t: ^testing.T) {
	machine, virtio := machine_with_virtio(8)
	defer rv.machine_destroy(&machine)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_SEL, 1)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_QUEUE_NUM_MAX), 0)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_NUM, 8) // ignored: no queue 1
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_READY, 1)
	testing.expect_value(t, virtio.registers.queue_num, 0)
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_QUEUE_READY), 0)
	// A queue size above the largest is cut down to it.
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_SEL, 0)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_NUM, 100)
	testing.expect_value(t, virtio.registers.queue_num, 8)
}

@(test)
registers_take_4_byte_accesses :: proc(t: ^testing.T) {
	machine, _ := machine_with_virtio(8)
	defer rv.machine_destroy(&machine)
	_, ok := rv.machine_load(&machine, reg(devices.VIRTIO_MMIO_MAGIC), 1)
	testing.expect(t, !ok)
	testing.expect(t, !rv.machine_store(&machine, reg(devices.VIRTIO_MMIO_STATUS), 8, 1))
	// The config space takes any size: the capacity's low byte.
	byte_value, byte_ok := rv.machine_load(&machine, reg(devices.VIRTIO_MMIO_CONFIG), 1)
	testing.expect(t, byte_ok)
	testing.expect_value(t, byte_value, 8)
}

@(test)
undo_puts_the_status_back :: proc(t: ^testing.T) {
	// sw t0, 0x70(s0): STATUS = 1. Stepping back makes it 0 again.
	machine, virtio := machine_with_virtio(8)
	defer rv.machine_destroy(&machine)
	SW_T0_0x70_S0 :: u32(0x0654_2823)
	rv.machine_store(&machine, rv.RAM_BASE, 4, u64(SW_T0_0x70_S0))
	machine.cpu.pc = rv.RAM_BASE
	machine.cpu.regs[8] = rv.VIRTIO_BASE // s0
	machine.cpu.regs[5] = 1 // t0: ACKNOWLEDGE

	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, virtio.registers.status, 1)
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect_value(t, virtio.registers.status, 0)
}

// --- Requests (devices/virtio_queue.odin) ---
//
// Where the tests put queue 0 and the requests in RAM. Request r uses
// descriptors 3r, 3r + 1, 3r + 2 (header, data, status), as xv6 does.

@(private = "file")
DESC :: rv.RAM_BASE + 0x1000 // descriptor table
@(private = "file")
AVAIL :: rv.RAM_BASE + 0x2000 // available ring
@(private = "file")
USED :: rv.RAM_BASE + 0x3000 // used ring
@(private = "file")
HEADER :: rv.RAM_BASE + 0x4000 // request r's header at + 16r
@(private = "file")
STATUS :: rv.RAM_BASE + 0x4800 // request r's status byte at + r
@(private = "file")
DATA :: rv.RAM_BASE + 0x5000 // request r's data at + 1024r

// What machine_with_queue puts in disk byte `index`.
@(private = "file")
disk_byte :: proc(index: int) -> u8 {return u8(index * 7)}

@(private = "file")
put :: proc(machine: ^rv.Machine, address: u64, size: u64, value: u64) {
	rv.machine_store(machine, address, size, value)
}

@(private = "file")
get :: proc(machine: ^rv.Machine, address: u64, size: u64) -> u64 {
	value, _ := rv.machine_load(machine, address, size)
	return value
}

// A disk of `sectors` sectors, byte i of it being i * 7 (so every byte
// says where it came from), set up as xv6's virtio_disk_init does.
@(private = "file")
machine_with_queue :: proc(sectors: int) -> (rv.Machine, ^devices.Virtio) {
	machine, virtio := machine_with_virtio(sectors)
	for &byte_value, index in virtio.disk {
		byte_value = disk_byte(index)
	}
	write32(&machine, devices.VIRTIO_MMIO_STATUS, 1 | 2)
	write32(&machine, devices.VIRTIO_MMIO_STATUS, 1 | 2 | 8)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_NUM, 8)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_DESC_LOW, DESC)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_DRIVER_LOW, AVAIL)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_DEVICE_LOW, USED)
	write32(&machine, devices.VIRTIO_MMIO_QUEUE_READY, 1)
	write32(&machine, devices.VIRTIO_MMIO_STATUS, 1 | 2 | 8 | 4)
	return machine, virtio
}

// Puts request r in RAM (header, the three descriptors, status 0xff as
// xv6 sets it) and its head on the available ring, as virtio_disk_rw
// does; the device sees it at the next notify.
@(private = "file")
add_request :: proc(machine: ^rv.Machine, r: u64, type: u32, sector: u64, length: u32) {
	head := 3 * r
	put(machine, HEADER + 16 * r, 4, u64(type))
	put(machine, HEADER + 16 * r + 8, 8, sector)
	put(machine, STATUS + r, 1, 0xff)
	// The device writes the data buffer for a read (IN), reads it for a write.
	data_flags := devices.VIRTQ_DESC_F_NEXT
	if type == devices.VIRTIO_BLK_T_IN {
		data_flags |= devices.VIRTQ_DESC_F_WRITE
	}
	descriptor :: proc(machine: ^rv.Machine, index: u64, address: u64, length: u32, flags: u16, next: u64) {
		at := DESC + 16 * index
		put(machine, at, 8, address)
		put(machine, at + 8, 4, u64(length))
		put(machine, at + 12, 2, u64(flags))
		put(machine, at + 14, 2, next)
	}
	descriptor(machine, head, HEADER + 16 * r, 16, devices.VIRTQ_DESC_F_NEXT, head + 1)
	descriptor(machine, head + 1, DATA + 1024 * r, length, data_flags, head + 2)
	descriptor(machine, head + 2, STATUS + r, 1, devices.VIRTQ_DESC_F_WRITE, 0)
	idx := get(machine, AVAIL + 2, 2)
	put(machine, AVAIL + 4 + 2 * (idx % 8), 2, head)
	put(machine, AVAIL + 2, 2, idx + 1)
}

@(private = "file")
notify :: proc(machine: ^rv.Machine) {
	write32(machine, devices.VIRTIO_MMIO_QUEUE_NOTIFY, 0)
}

@(test)
a_read_copies_sectors_into_ram :: proc(t: ^testing.T) {
	machine, virtio := machine_with_queue(8)
	defer rv.machine_destroy(&machine)
	// Read sectors 1 and 2 (1024 bytes, xv6's block size).
	add_request(&machine, 0, devices.VIRTIO_BLK_T_IN, 1, 1024)
	notify(&machine)

	data, _ := rv.bus_ram_slice(&machine.bus, DATA, 1024)
	testing.expect(t, string(data) == string(virtio.disk[512:1536]))
	testing.expect_value(t, get(&machine, STATUS, 1), 0) // done
	// The used ring: idx 1, and its entry says descriptor 0, 1025 bytes
	// written (the data and the status byte).
	testing.expect_value(t, get(&machine, USED + 2, 2), 1)
	testing.expect_value(t, get(&machine, USED + 4, 4), 0)
	testing.expect_value(t, get(&machine, USED + 8, 4), 1025)
	// The interrupt, until the driver acknowledges it.
	testing.expect(t, devices.virtio_interrupt(virtio))
	testing.expect_value(t, read32(&machine, devices.VIRTIO_MMIO_INTERRUPT_STATUS), 1)
	write32(&machine, devices.VIRTIO_MMIO_INTERRUPT_ACK, 1)
	testing.expect(t, !devices.virtio_interrupt(virtio))
}

@(test)
a_write_copies_ram_onto_the_disk :: proc(t: ^testing.T) {
	machine, virtio := machine_with_queue(8)
	defer rv.machine_destroy(&machine)
	data, _ := rv.bus_ram_slice(&machine.bus, DATA, 512)
	for &byte_value in data {
		byte_value = 0xab
	}
	add_request(&machine, 0, devices.VIRTIO_BLK_T_OUT, 3, 512)
	notify(&machine)

	testing.expect_value(t, virtio.disk[3 * 512], 0xab)
	testing.expect_value(t, virtio.disk[4 * 512 - 1], 0xab)
	testing.expect_value(t, virtio.disk[4 * 512], disk_byte(4 * 512)) // the next sector untouched
	testing.expect_value(t, get(&machine, STATUS, 1), 0)
	testing.expect_value(t, get(&machine, USED + 8, 4), 1) // only the status byte written
}

@(test)
past_the_end_of_the_disk_is_an_io_error :: proc(t: ^testing.T) {
	machine, _ := machine_with_queue(8)
	defer rv.machine_destroy(&machine)
	// Sector 7 is the last: 1024 bytes from there would need sector 8 too.
	add_request(&machine, 0, devices.VIRTIO_BLK_T_IN, 7, 1024)
	notify(&machine)
	testing.expect_value(t, get(&machine, STATUS, 1), u64(devices.VIRTIO_BLK_S_IOERR))
	testing.expect_value(t, get(&machine, DATA, 8), 0) // nothing read
	testing.expect_value(t, get(&machine, USED + 2, 2), 1) // but it is done
}

@(test)
other_request_types_are_unsupported :: proc(t: ^testing.T) {
	machine, _ := machine_with_queue(8)
	defer rv.machine_destroy(&machine)
	add_request(&machine, 0, 8, 0, 20) // 8: "get ID", a feature not offered
	notify(&machine)
	testing.expect_value(t, get(&machine, STATUS, 1), u64(devices.VIRTIO_BLK_S_UNSUPP))
}

@(test)
one_notify_does_every_new_request :: proc(t: ^testing.T) {
	machine, virtio := machine_with_queue(8)
	defer rv.machine_destroy(&machine)
	add_request(&machine, 0, devices.VIRTIO_BLK_T_IN, 0, 512)
	add_request(&machine, 1, devices.VIRTIO_BLK_T_IN, 2, 512)
	notify(&machine)
	testing.expect_value(t, get(&machine, USED + 2, 2), 2)
	testing.expect_value(t, get(&machine, USED + 12, 4), 3) // the second entry: head 3
	testing.expect_value(t, get(&machine, DATA + 1024, 1), u64(disk_byte(2 * 512)))
	testing.expect_value(t, virtio.registers.last_avail, 2)
	// A notify with nothing new does nothing.
	notify(&machine)
	testing.expect_value(t, get(&machine, USED + 2, 2), 2)
}

@(test)
no_interrupt_flag_is_obeyed :: proc(t: ^testing.T) {
	machine, virtio := machine_with_queue(8)
	defer rv.machine_destroy(&machine)
	put(&machine, AVAIL, 2, u64(devices.VIRTQ_AVAIL_F_NO_INTERRUPT))
	add_request(&machine, 0, devices.VIRTIO_BLK_T_IN, 0, 512)
	notify(&machine)
	testing.expect_value(t, get(&machine, USED + 2, 2), 1) // done,
	testing.expect(t, !devices.virtio_interrupt(virtio)) // quietly
}

@(test)
a_chain_going_round_in_a_loop_needs_a_reset :: proc(t: ^testing.T) {
	machine, _ := machine_with_queue(8)
	defer rv.machine_destroy(&machine)
	add_request(&machine, 0, devices.VIRTIO_BLK_T_IN, 0, 512)
	// The status descriptor says "next: 0": back to the header, for ever.
	put(&machine, DESC + 16 * 2 + 12, 2, u64(devices.VIRTQ_DESC_F_WRITE | devices.VIRTQ_DESC_F_NEXT))
	notify(&machine)
	status := read32(&machine, devices.VIRTIO_MMIO_STATUS)
	testing.expect(t, status & u64(devices.VIRTIO_STATUS_NEEDS_RESET) != 0)
	testing.expect_value(t, get(&machine, USED + 2, 2), 0) // nothing done
	testing.expect_value(t, get(&machine, STATUS, 1), 0xff)
}

@(test)
undo_takes_a_request_back :: proc(t: ^testing.T) {
	// sw t0, 0x50(s0): queue notify, from a program, so it is recorded.
	machine, virtio := machine_with_queue(8)
	defer rv.machine_destroy(&machine)
	SW_T0_0x50_S0 :: u32(0x0454_2823)
	notify_from_program :: proc(machine: ^rv.Machine) {
		rv.machine_store(machine, rv.RAM_BASE, 4, u64(SW_T0_0x50_S0))
		machine.cpu.pc = rv.RAM_BASE
		machine.cpu.regs[8] = rv.VIRTIO_BASE // s0
		machine.cpu.regs[5] = 0 // t0: queue 0
	}

	// A read: stepping back takes the bytes out of RAM again, and the
	// status byte, the used ring and the device's count go back.
	add_request(&machine, 0, devices.VIRTIO_BLK_T_IN, 1, 1024)
	notify_from_program(&machine)
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, get(&machine, DATA, 1), u64(disk_byte(512)))
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect_value(t, get(&machine, DATA, 8), 0)
	testing.expect_value(t, get(&machine, STATUS, 1), 0xff)
	testing.expect_value(t, get(&machine, USED + 2, 2), 0)
	testing.expect_value(t, get(&machine, USED + 8, 4), 0)
	testing.expect_value(t, virtio.registers.last_avail, 0)
	testing.expect(t, !devices.virtio_interrupt(virtio))
	testing.expect_value(t, len(virtio.undo_log), 0)

	// A write: stepping back puts the disk's old bytes back.
	put(&machine, HEADER, 4, u64(devices.VIRTIO_BLK_T_OUT))
	put(&machine, DESC + 16 + 12, 2, u64(devices.VIRTQ_DESC_F_NEXT)) // the device reads the data now
	put(&machine, DATA, 1, 0xab)
	notify_from_program(&machine)
	testing.expect(t, rv.machine_step(&machine) == nil)
	testing.expect_value(t, virtio.disk[512], 0xab)
	testing.expect(t, rv.machine_step_back(&machine))
	testing.expect_value(t, virtio.disk[512], disk_byte(512))
}
