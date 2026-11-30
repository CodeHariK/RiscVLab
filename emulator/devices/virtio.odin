package devices

import "core:mem"
import rv "../core"

// The virtio disk: a block device as QEMU's `virt` board has it, and the
// one xv6 keeps its file system on (docs: virtio). Virtio is a standard
// way for a virtual machine to talk to its host's devices with little
// work per transfer; this is its MMIO form, version 2, at rv.VIRTIO_BASE,
// wired to the PLIC's source 1.
//
// The driver and the device share three arrays in RAM, the queue (here
// queue 0, up to VIRTIO_QUEUE_SIZE entries): descriptors (each one piece
// of a request: an address, a length, flags), the available ring (requests
// the driver has put in) and the used ring (requests the device has done).
// The registers below set that up and say when there is work:
//
//   offset  register              read / write
//   0x000   magic                 "virt" (0x74726976)
//   0x004   version               2
//   0x008   device ID             2: a block device (0: no device here)
//   0x00c   vendor ID             "QEMU" (0x554d4551)
//   0x010   device features       the 32-bit word picked by 0x014
//   0x014   device features sel   which word (0 or 1)
//   0x020   driver features       the word picked by 0x024: what the driver uses
//   0x024   driver features sel
//   0x030   queue sel             which queue the queue registers mean (only 0)
//   0x034   queue num max         its largest size (VIRTIO_QUEUE_SIZE; 0 for no queue)
//   0x038   queue num             the size the driver picked
//   0x044   queue ready           1: the queue is set up
//   0x050   queue notify          write: "there is work in this queue"
//   0x060   interrupt status      bit 0: the used ring has news
//   0x064   interrupt ack         write: clear those bits
//   0x070   status                the setup steps done (VIRTIO_STATUS_*)
//   0x080   queue desc low/high   the descriptors' address (0x084 the high half)
//   0x090   queue driver          the available ring's
//   0x0a0   queue device          the used ring's
//   0x100   config: capacity      the disk's size in 512-byte sectors (8 bytes)
//
// Setup, as xv6's virtio_disk_init does it: check magic, version, device
// and vendor; status = 0 (reset); set ACKNOWLEDGE, then DRIVER; read the
// device features and write back the ones it uses; set FEATURES_OK and
// read it back (the device clears it if it can't do what was asked);
// pick queue 0, check it isn't ready yet and is big enough, give its size
// and the three addresses, set it ready; set DRIVER_OK.
//
// The registers are 4 bytes, and only 4-byte accesses work on them; the
// config space takes any size. Other offsets read 0 and ignore writes.
// What a queue notify does is in virtio_queue.odin.

VIRTIO_MAGIC :: u32(0x7472_6976) // "virt", little-endian
VIRTIO_VERSION :: u32(2)
VIRTIO_DEVICE_BLOCK :: u32(2)
VIRTIO_VENDOR :: u32(0x554d_4551) // "QEMU"
VIRTIO_QUEUE_SIZE :: u32(8) // queue 0's largest size: xv6's NUM
VIRTIO_SECTOR_SIZE :: u64(512)

VIRTIO_MMIO_MAGIC :: u64(0x000)
VIRTIO_MMIO_VERSION :: u64(0x004)
VIRTIO_MMIO_DEVICE_ID :: u64(0x008)
VIRTIO_MMIO_VENDOR_ID :: u64(0x00c)
VIRTIO_MMIO_DEVICE_FEATURES :: u64(0x010)
VIRTIO_MMIO_DEVICE_FEATURES_SEL :: u64(0x014)
VIRTIO_MMIO_DRIVER_FEATURES :: u64(0x020)
VIRTIO_MMIO_DRIVER_FEATURES_SEL :: u64(0x024)
VIRTIO_MMIO_QUEUE_SEL :: u64(0x030)
VIRTIO_MMIO_QUEUE_NUM_MAX :: u64(0x034)
VIRTIO_MMIO_QUEUE_NUM :: u64(0x038)
VIRTIO_MMIO_QUEUE_READY :: u64(0x044)
VIRTIO_MMIO_QUEUE_NOTIFY :: u64(0x050)
VIRTIO_MMIO_INTERRUPT_STATUS :: u64(0x060)
VIRTIO_MMIO_INTERRUPT_ACK :: u64(0x064)
VIRTIO_MMIO_STATUS :: u64(0x070)
VIRTIO_MMIO_QUEUE_DESC_LOW :: u64(0x080)
VIRTIO_MMIO_QUEUE_DESC_HIGH :: u64(0x084)
VIRTIO_MMIO_QUEUE_DRIVER_LOW :: u64(0x090)
VIRTIO_MMIO_QUEUE_DRIVER_HIGH :: u64(0x094)
VIRTIO_MMIO_QUEUE_DEVICE_LOW :: u64(0x0a0)
VIRTIO_MMIO_QUEUE_DEVICE_HIGH :: u64(0x0a4)
VIRTIO_MMIO_CONFIG :: u64(0x100) // the block device's config: capacity first

// The setup steps the driver has done, in STATUS.
VIRTIO_STATUS_ACKNOWLEDGE :: u32(1) // "I see a virtio device"
VIRTIO_STATUS_DRIVER :: u32(2) // "and I have a driver for it"
VIRTIO_STATUS_DRIVER_OK :: u32(4) // "and it is running"
VIRTIO_STATUS_FEATURES_OK :: u32(8) // "and we agree on the features"
VIRTIO_STATUS_FAILED :: u32(128) // "I gave up"

// What the device offers, as two 32-bit words: only VERSION_1 (bit 32),
// which every version-2 device must. No optional block features: no
// read-only flag, no multiple queues, no event index.
VIRTIO_DEVICE_FEATURES :: [2]u32{0, 1}

// The device's registers: everything undo puts back (virtio_save).
Virtio_Registers :: struct {
	queue_desc:          u64, // the descriptors' address
	queue_driver:        u64, // the available ring's
	queue_device:        u64, // the used ring's
	driver_features:     [2]u32,
	queue_num:           u32,
	status:              u8,
	device_features_sel: u8,
	driver_features_sel: u8,
	queue_sel:           u8,
	queue_ready:         bool,
	interrupt_status:    u8,
	// How many available-ring entries the device has done (wrapping at
	// 65536, like the ring's idx): it isn't a register the driver sees.
	last_avail:          u16,
}

// What undo puts back (virtio_save): the registers, and how long the log
// of overwritten RAM and disk bytes was.
@(private = "file")
Virtio_Saved :: struct {
	registers:  Virtio_Registers,
	log_length: u64,
}
#assert(size_of(Virtio_Saved) <= rv.DEVICE_STATE_SIZE)

Virtio :: struct {
	registers: Virtio_Registers,
	// The disk's bytes: a copy of the image file, so the program's writes
	// never change the file. Empty: no disk, and the device reads as
	// "nothing here" (device ID 0), as QEMU's empty virtio slots do.
	disk:      []u8,
	// The machine's RAM, which requests read and write directly (as DMA).
	ram:       []u8,
	// The RAM and disk bytes requests overwrote, for undo
	// (virtio_queue.odin); empty in builds that don't record steps.
	undo_log:  [dynamic]u8,
}

// Creates the virtio device at rv.VIRTIO_BASE with a copy of `image` as
// its disk (nil: no disk) and attaches it to the bus, which frees it in
// bus_destroy. nil if the bus has no room.
virtio_attach :: proc(bus: ^rv.Bus, image: []u8) -> ^Virtio {
	virtio := new(Virtio)
	virtio.ram = bus.ram
	if len(image) > 0 {
		virtio.disk = make([]u8, len(image))
		copy(virtio.disk, image)
	}
	device := rv.Device {
		name    = "virtio",
		base    = rv.VIRTIO_BASE,
		size    = rv.VIRTIO_SIZE,
		data    = virtio,
		load    = virtio_peek, // reading changes nothing
		peek    = virtio_peek,
		store   = virtio_store,
		save    = virtio_save,
		restore = virtio_restore,
		destroy = virtio_destroy,
	}
	if !rv.bus_attach(bus, device) {
		virtio_destroy(virtio)
		return nil
	}
	return virtio
}

// Its interrupt line, into the PLIC: the used ring has news the driver
// hasn't acknowledged.
virtio_interrupt :: proc(virtio: ^Virtio) -> bool {
	return virtio.registers.interrupt_status != 0
}

// The name of the register at `offset`, for the debugger: "status",
// "queue_desc_low", "capacity" (the config space's 8 bytes); "" between
// the registers.
virtio_register_name :: proc(offset: u64) -> string {
	switch offset {
	case VIRTIO_MMIO_MAGIC: return "magic"
	case VIRTIO_MMIO_VERSION: return "version"
	case VIRTIO_MMIO_DEVICE_ID: return "device_id"
	case VIRTIO_MMIO_VENDOR_ID: return "vendor_id"
	case VIRTIO_MMIO_DEVICE_FEATURES: return "device_features"
	case VIRTIO_MMIO_DEVICE_FEATURES_SEL: return "device_features_sel"
	case VIRTIO_MMIO_DRIVER_FEATURES: return "driver_features"
	case VIRTIO_MMIO_DRIVER_FEATURES_SEL: return "driver_features_sel"
	case VIRTIO_MMIO_QUEUE_SEL: return "queue_sel"
	case VIRTIO_MMIO_QUEUE_NUM_MAX: return "queue_num_max"
	case VIRTIO_MMIO_QUEUE_NUM: return "queue_num"
	case VIRTIO_MMIO_QUEUE_READY: return "queue_ready"
	case VIRTIO_MMIO_QUEUE_NOTIFY: return "queue_notify"
	case VIRTIO_MMIO_INTERRUPT_STATUS: return "interrupt_status"
	case VIRTIO_MMIO_INTERRUPT_ACK: return "interrupt_ack"
	case VIRTIO_MMIO_STATUS: return "status"
	case VIRTIO_MMIO_QUEUE_DESC_LOW: return "queue_desc_low"
	case VIRTIO_MMIO_QUEUE_DESC_HIGH: return "queue_desc_high"
	case VIRTIO_MMIO_QUEUE_DRIVER_LOW: return "queue_driver_low"
	case VIRTIO_MMIO_QUEUE_DRIVER_HIGH: return "queue_driver_high"
	case VIRTIO_MMIO_QUEUE_DEVICE_LOW: return "queue_device_low"
	case VIRTIO_MMIO_QUEUE_DEVICE_HIGH: return "queue_device_high"
	}
	if offset >= VIRTIO_MMIO_CONFIG && offset < VIRTIO_MMIO_CONFIG + 8 {
		return "capacity"
	}
	return ""
}

// The disk's size in 512-byte sectors (the config space's capacity).
virtio_capacity :: proc(virtio: ^Virtio) -> u64 {
	return u64(len(virtio.disk)) / VIRTIO_SECTOR_SIZE
}

@(private = "file")
virtio_peek :: proc(data: rawptr, offset: u64, size: u64, _: u64) -> (value: u64, ok: bool) {
	virtio := (^Virtio)(data)
	registers := &virtio.registers
	if offset >= VIRTIO_MMIO_CONFIG {
		// The config space, any size: the 8-byte capacity, then zeros.
		config := offset - VIRTIO_MMIO_CONFIG
		if size != 1 && size != 2 && size != 4 && size != 8 {
			return 0, false
		}
		if config + size > 8 {
			return 0, true
		}
		return (virtio_capacity(virtio) >> (config * 8)) & ((u64(1) << (size * 8)) - 1 if size < 8 else max(u64)), true
	}
	if size != 4 {
		return 0, false
	}
	has_disk := len(virtio.disk) > 0
	queue_zero := registers.queue_sel == 0
	switch offset {
	case VIRTIO_MMIO_MAGIC:
		return u64(VIRTIO_MAGIC), true
	case VIRTIO_MMIO_VERSION:
		return u64(VIRTIO_VERSION), true
	case VIRTIO_MMIO_DEVICE_ID:
		return u64(VIRTIO_DEVICE_BLOCK if has_disk else 0), true
	case VIRTIO_MMIO_VENDOR_ID:
		return u64(VIRTIO_VENDOR), true
	case VIRTIO_MMIO_DEVICE_FEATURES:
		features := VIRTIO_DEVICE_FEATURES
		return u64(features[registers.device_features_sel & 1]), true
	case VIRTIO_MMIO_QUEUE_NUM_MAX:
		return u64(VIRTIO_QUEUE_SIZE if queue_zero && has_disk else 0), true
	case VIRTIO_MMIO_QUEUE_READY:
		return u64(1 if queue_zero && registers.queue_ready else 0), true
	case VIRTIO_MMIO_INTERRUPT_STATUS:
		return u64(registers.interrupt_status), true
	case VIRTIO_MMIO_STATUS:
		return u64(registers.status), true
	}
	return 0, true // write-only and unused offsets
}

@(private = "file")
virtio_store :: proc(data: rawptr, offset: u64, size: u64, value: u64, _: u64) -> (ok: bool) {
	virtio := (^Virtio)(data)
	registers := &virtio.registers
	if offset >= VIRTIO_MMIO_CONFIG {
		return size == 1 || size == 2 || size == 4 || size == 8 // capacity is read-only
	}
	if size != 4 {
		return false
	}
	word := u32(value)
	queue_zero := registers.queue_sel == 0
	switch offset {
	case VIRTIO_MMIO_DEVICE_FEATURES_SEL:
		registers.device_features_sel = u8(word & 1)
	case VIRTIO_MMIO_DRIVER_FEATURES:
		registers.driver_features[registers.driver_features_sel & 1] = word
	case VIRTIO_MMIO_DRIVER_FEATURES_SEL:
		registers.driver_features_sel = u8(word & 1)
	case VIRTIO_MMIO_QUEUE_SEL:
		registers.queue_sel = u8(min(word, 255))
	case VIRTIO_MMIO_QUEUE_NUM:
		if queue_zero {
			registers.queue_num = min(word, VIRTIO_QUEUE_SIZE)
		}
	case VIRTIO_MMIO_QUEUE_READY:
		if queue_zero {
			registers.queue_ready = word & 1 != 0
		}
	case VIRTIO_MMIO_QUEUE_NOTIFY:
		virtio_notify(virtio, word)
	case VIRTIO_MMIO_INTERRUPT_ACK:
		registers.interrupt_status &= ~u8(word)
	case VIRTIO_MMIO_STATUS:
		virtio_set_status(virtio, word)
	case VIRTIO_MMIO_QUEUE_DESC_LOW:
		set_low_half(&registers.queue_desc, word, queue_zero)
	case VIRTIO_MMIO_QUEUE_DESC_HIGH:
		set_high_half(&registers.queue_desc, word, queue_zero)
	case VIRTIO_MMIO_QUEUE_DRIVER_LOW:
		set_low_half(&registers.queue_driver, word, queue_zero)
	case VIRTIO_MMIO_QUEUE_DRIVER_HIGH:
		set_high_half(&registers.queue_driver, word, queue_zero)
	case VIRTIO_MMIO_QUEUE_DEVICE_LOW:
		set_low_half(&registers.queue_device, word, queue_zero)
	case VIRTIO_MMIO_QUEUE_DEVICE_HIGH:
		set_high_half(&registers.queue_device, word, queue_zero)
	}
	return true // read-only and unused offsets ignore writes
}

// A write to STATUS. 0 resets the device: every register back to its
// start, the queue forgotten. Otherwise the bits are kept, except
// FEATURES_OK when the driver asked for a feature the device doesn't
// offer: then the driver reads it back as 0 and knows to give up.
@(private = "file")
virtio_set_status :: proc(virtio: ^Virtio, status: u32) {
	if status == 0 {
		virtio.registers = {}
		return
	}
	accepted := status
	offered := VIRTIO_DEVICE_FEATURES
	asked := virtio.registers.driver_features
	if asked[0] & ~offered[0] != 0 || asked[1] & ~offered[1] != 0 {
		accepted &= ~VIRTIO_STATUS_FEATURES_OK
	}
	virtio.registers.status = u8(accepted)
}

// The two halves of a 64-bit queue address, written separately (only
// for queue 0; the other queues don't exist).
@(private = "file")
set_low_half :: proc(address: ^u64, word: u32, queue_zero: bool) {
	if queue_zero {
		address^ = (address^ & 0xFFFF_FFFF_0000_0000) | u64(word)
	}
}

@(private = "file")
set_high_half :: proc(address: ^u64, word: u32, queue_zero: bool) {
	if queue_zero {
		address^ = (address^ & 0xFFFF_FFFF) | u64(word) << 32
	}
}

@(private = "file")
virtio_save :: proc(data: rawptr) -> rv.Device_State {
	virtio := (^Virtio)(data)
	saved := Virtio_Saved {
		registers  = virtio.registers,
		log_length = u64(len(virtio.undo_log)),
	}
	state: rv.Device_State
	mem.copy(&state, &saved, size_of(saved))
	return state
}

@(private = "file")
virtio_restore :: proc(data: rawptr, state: rv.Device_State) {
	virtio := (^Virtio)(data)
	saved: Virtio_Saved
	state := state
	mem.copy(&saved, &state, size_of(saved))
	virtio.registers = saved.registers
	virtio_undo_writes(virtio, int(saved.log_length))
}

@(private = "file")
virtio_destroy :: proc(data: rawptr) {
	virtio := (^Virtio)(data)
	delete(virtio.disk)
	delete(virtio.undo_log)
	free(virtio)
}
