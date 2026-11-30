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
