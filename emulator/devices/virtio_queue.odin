package devices

import "core:mem"
import rv "../core"

// The virtio disk's requests: what happens when the driver writes queue
// notify (docs: virtio). The device reads queue 0's three arrays straight
// from RAM, as real hardware does over DMA (no page table: the addresses
// are physical):
//
//   descriptor table, 16 bytes each:  address u64, length u32, flags u16, next u16
//   available ring (the driver's):    flags u16, idx u16, ring[queue_num] u16
//   used ring (the device's):         flags u16, idx u16, ring[queue_num] {id u32, length u32}
//
// For every entry the driver has added to the available ring since last
// time (idx counts them, wrapping at 65536; last_avail is how far the
// device has got), the device follows that descriptor chain. A disk
// request is a chain of three or more, as xv6's virtio_disk_rw builds it:
//
//   header (device reads, 16 bytes)   type u32 (0 read, 1 write), reserved u32, sector u64
//   data (one or more buffers)        the bytes to read into (device writes) or to write
//   status (device writes, 1 byte)    0 done, 1 I/O error, 2 unsupported
//
// It does the transfer, puts {head descriptor, bytes it wrote} on the
// used ring, adds 1 to the used idx, and raises interrupt status bit 0
// (the PLIC's source 1), unless the driver set NO_INTERRUPT in the
// available ring's flags. All of this happens at once, inside the store
// to queue notify: the disk takes no time.
//
// A request the device can't make sense of (an address outside RAM, a
// chain longer than the queue or going round in a loop, a header or
// status buffer the wrong way round) sets DEVICE_NEEDS_RESET in status and
// stops the queue, as the spec allows; a well-formed request for sectors
// past the end of the disk just gets status 1.
//
// Undo: the device writes RAM and the disk behind the CPU's back, so the
// step's undo record doesn't know those bytes. The device keeps its own
// log of what it overwrote (undo_log; only in builds that record steps),
// and its saved state holds the log's length: restoring replays the log
// back to that length.

VIRTQ_DESC_F_NEXT :: u16(1) // the chain goes on at descriptor `next`
VIRTQ_DESC_F_WRITE :: u16(2) // the device writes this buffer (else reads it)
VIRTQ_AVAIL_F_NO_INTERRUPT :: u16(1) // "don't interrupt me for these"

VIRTIO_BLK_T_IN :: u32(0) // read sectors from the disk into RAM
VIRTIO_BLK_T_OUT :: u32(1) // write sectors from RAM to the disk
VIRTIO_BLK_S_OK :: u8(0)
VIRTIO_BLK_S_IOERR :: u8(1)
VIRTIO_BLK_S_UNSUPP :: u8(2)

VIRTIO_STATUS_NEEDS_RESET :: u32(64) // "something went wrong: reset me"
VIRTIO_INTERRUPT_USED :: u8(1) // interrupt status: the used ring has news

Virtq_Desc :: struct {
	address: u64,
	length:  u32,
	flags:   u16,
	next:    u16,
}

// One undo log entry, written after the bytes it saved, so the log can be
// read back from its end.
@(private = "file")
Log_Entry :: struct {
	offset:  u64, // into RAM or the disk
	length:  u64,
	on_disk: bool,
}

// A write to queue notify: do every new request in queue `queue`.
virtio_notify :: proc(virtio: ^Virtio, queue: u32) {
	registers := &virtio.registers
	running := registers.status & u8(VIRTIO_STATUS_DRIVER_OK) != 0
	broken := registers.status & u8(VIRTIO_STATUS_NEEDS_RESET) != 0
	if queue != 0 || !registers.queue_ready || !running || broken || registers.queue_num == 0 || len(virtio.disk) == 0 {
		return
	}
	if !virtio_do_requests(virtio) {
		registers.status |= u8(VIRTIO_STATUS_NEEDS_RESET)
	}
}

// Every new entry in the available ring. false: the queue is broken.
@(private = "file")
virtio_do_requests :: proc(virtio: ^Virtio) -> bool {
	registers := &virtio.registers
	num := u64(registers.queue_num)
	avail := registers.queue_driver
	used := registers.queue_device
	avail_idx := u16(ram_read(virtio, avail + 2, 2) or_return)
	did_some := false
	for registers.last_avail != avail_idx {
		slot := u64(registers.last_avail) % num
		head := u16(ram_read(virtio, avail + 4 + 2 * slot, 2) or_return)
		written := virtio_request(virtio, head) or_return

		// The used ring: {head, bytes written} in the next slot, then idx + 1.
		used_idx := u16(ram_read(virtio, used + 2, 2) or_return)
		element := used + 4 + 8 * (u64(used_idx) % num)
		ram_write(virtio, element, 4, u64(head)) or_return
		ram_write(virtio, element + 4, 4, u64(written)) or_return
		ram_write(virtio, used + 2, 2, u64(used_idx + 1)) or_return
		registers.last_avail += 1
		did_some = true
	}
	avail_flags := u16(ram_read(virtio, avail, 2) or_return)
	if did_some && avail_flags & VIRTQ_AVAIL_F_NO_INTERRUPT == 0 {
		registers.interrupt_status |= VIRTIO_INTERRUPT_USED
	}
	return true
}

// One request, the chain starting at descriptor `head`. Returns the
// number of bytes the device wrote into the request's buffers (the data
// for a read, and the status byte); ok = false: the chain is broken.
@(private = "file")
virtio_request :: proc(virtio: ^Virtio, head: u16) -> (written: u32, ok: bool) {
	chain: [VIRTIO_QUEUE_SIZE]Virtq_Desc
	count := virtio_read_chain(virtio, head, &chain) or_return
	if count < 2 {
		return 0, false
	}
	header := chain[0]
	status := chain[count - 1]
	data := chain[1:count - 1]
	if header.length < 16 || header.flags & VIRTQ_DESC_F_WRITE != 0 || status.flags & VIRTQ_DESC_F_WRITE == 0 || status.length < 1 {
		return 0, false
	}
	type := u32(ram_read(virtio, header.address, 4) or_return)
	sector := ram_read(virtio, header.address + 8, 8) or_return

	result := VIRTIO_BLK_S_OK
	switch type {
	case VIRTIO_BLK_T_IN, VIRTIO_BLK_T_OUT:
		reading := type == VIRTIO_BLK_T_IN
		// Check every buffer before moving a byte: the right direction,
		// inside RAM. A broken one stops the queue with nothing done.
		total: u64
		for buffer in data {
			device_writes := buffer.flags & VIRTQ_DESC_F_WRITE != 0
			if device_writes != reading {
				return 0, false
			}
			ram_slice(virtio, buffer.address, u64(buffer.length)) or_return
			total += u64(buffer.length)
		}
		disk_length := u64(len(virtio.disk))
		if sector > disk_length / VIRTIO_SECTOR_SIZE || total > disk_length - sector * VIRTIO_SECTOR_SIZE {
			result = VIRTIO_BLK_S_IOERR // past the end of the disk
			break
		}
		position := sector * VIRTIO_SECTOR_SIZE
		for buffer in data {
			memory, _ := ram_slice(virtio, buffer.address, u64(buffer.length))
			length := u64(buffer.length)
			if reading {
				log_write(virtio, buffer.address - rv.RAM_BASE, memory, false)
				copy(memory, virtio.disk[position:position + length])
				written += buffer.length
			} else {
				log_write(virtio, position, virtio.disk[position:position + length], true)
				copy(virtio.disk[position:position + length], memory)
			}
			position += length
		}
	case:
		result = VIRTIO_BLK_S_UNSUPP // flush, get ID, ...: not offered
	}
	ram_write(virtio, status.address, 1, u64(result)) or_return
	return written + 1, true
}

// Follows the chain from `head` into `chain`; returns how many
// descriptors. ok = false: a descriptor outside the table or RAM, or a
// chain longer than the queue (it must go round in a loop).
@(private = "file")
virtio_read_chain :: proc(virtio: ^Virtio, head: u16, chain: ^[VIRTIO_QUEUE_SIZE]Virtq_Desc) -> (count: int, ok: bool) {
	num := int(virtio.registers.queue_num)
	index := head
	for {
		if count == num || int(index) >= num {
			return 0, false
		}
		at := virtio.registers.queue_desc + 16 * u64(index)
		descriptor := Virtq_Desc {
			address = ram_read(virtio, at, 8) or_return,
			length  = u32(ram_read(virtio, at + 8, 4) or_return),
			flags   = u16(ram_read(virtio, at + 12, 2) or_return),
			next    = u16(ram_read(virtio, at + 14, 2) or_return),
		}
		chain[count] = descriptor
		count += 1
		if descriptor.flags & VIRTQ_DESC_F_NEXT == 0 {
			return count, true
		}
		index = descriptor.next
	}
}

// The RAM bytes at physical [address, address + length). ok = false if any
// of them is outside RAM.
@(private = "file")
ram_slice :: proc(virtio: ^Virtio, address: u64, length: u64) -> (bytes: []u8, ok: bool) {
	if address < rv.RAM_BASE {
		return nil, false
	}
	offset := address - rv.RAM_BASE
	ram_length := u64(len(virtio.ram))
	if length > ram_length || offset > ram_length - length {
		return nil, false
	}
	return virtio.ram[offset:offset + length], true
}

// A little-endian value of `size` bytes from RAM.
@(private = "file")
ram_read :: proc(virtio: ^Virtio, address: u64, size: u64) -> (value: u64, ok: bool) {
	bytes := ram_slice(virtio, address, size) or_return
	for byte_value, index in bytes {
		value |= u64(byte_value) << (8 * u64(index))
	}
	return value, true
}

// Writes a little-endian value of `size` bytes to RAM, logged for undo.
@(private = "file")
ram_write :: proc(virtio: ^Virtio, address: u64, size: u64, value: u64) -> bool {
	bytes := ram_slice(virtio, address, size) or_return
	log_write(virtio, address - rv.RAM_BASE, bytes, false)
	for index in 0 ..< size {
		bytes[index] = u8(value >> (8 * index))
	}
	return true
}

// Before overwriting `old` (at `offset` in RAM, or on the disk): keep a
// copy for undo.
@(private = "file")
log_write :: proc(virtio: ^Virtio, offset: u64, old: []u8, on_disk: bool) {
	when rv.DEBUG_RECORD_STEPS {
		entry := Log_Entry {
			offset  = offset,
			length  = u64(len(old)),
			on_disk = on_disk,
		}
		append(&virtio.undo_log, ..old)
		append(&virtio.undo_log, ..mem.ptr_to_bytes(&entry))
	}
}

// Undo: puts back everything written since the log was `length` long,
// newest first.
virtio_undo_writes :: proc(virtio: ^Virtio, length: int) {
	for len(virtio.undo_log) > length {
		entry: Log_Entry
		end := len(virtio.undo_log) - size_of(Log_Entry)
		mem.copy(&entry, &virtio.undo_log[end], size_of(Log_Entry))
		start := end - int(entry.length)
		target := virtio.disk if entry.on_disk else virtio.ram
		copy(target[entry.offset:entry.offset + entry.length], virtio.undo_log[start:end])
		resize(&virtio.undo_log, start)
	}
}

// --- For the debugger: queue 0 as it is in RAM, read without changing
// anything ---

// What one request asks for: the chain from descriptor `head`, read from
// RAM now (the driver may have reused it since the device did it).
Virtio_Request :: struct {
	head:         u16,
	descriptors:  int, // in the chain, header and status included
	type:         u32, // VIRTIO_BLK_T_IN (read), VIRTIO_BLK_T_OUT (write), ...
	sector:       u64,
	data_address: u64, // the first data buffer
	data_length:  u64, // all the data buffers together
	status:       u8, // the status byte: VIRTIO_BLK_S_*, or 0xff as xv6 leaves it before
}

// The request whose chain starts at descriptor `head`; ok = false if
// queue 0 isn't set up or the chain is broken.
virtio_request_at :: proc(virtio: ^Virtio, head: u16) -> (request: Virtio_Request, ok: bool) {
	if !virtio.registers.queue_ready || virtio.registers.queue_num == 0 {
		return {}, false
	}
	chain: [VIRTIO_QUEUE_SIZE]Virtq_Desc
	count := virtio_read_chain(virtio, head, &chain) or_return
	if count < 2 {
		return {}, false
	}
	request.head = head
	request.descriptors = count
	request.type = u32(ram_read(virtio, chain[0].address, 4) or_return)
	request.sector = ram_read(virtio, chain[0].address + 8, 8) or_return
	request.status = u8(ram_read(virtio, chain[count - 1].address, 1) or_return)
	if count > 2 {
		request.data_address = chain[1].address
	}
	for buffer in chain[1:count - 1] {
		request.data_length += u64(buffer.length)
	}
	return request, true
}

// Descriptor `index` of queue 0's table.
virtio_descriptor :: proc(virtio: ^Virtio, index: u16) -> (descriptor: Virtq_Desc, ok: bool) {
	if !virtio.registers.queue_ready || u32(index) >= virtio.registers.queue_num {
		return {}, false
	}
	at := virtio.registers.queue_desc + 16 * u64(index)
	descriptor.address = ram_read(virtio, at, 8) or_return
	descriptor.length = u32(ram_read(virtio, at + 8, 4) or_return)
	descriptor.flags = u16(ram_read(virtio, at + 12, 2) or_return)
	descriptor.next = u16(ram_read(virtio, at + 14, 2) or_return)
	return descriptor, true
}

// The rings' idx counters: how many requests the driver has added, and
// how many the device has put on the used ring.
virtio_ring_indexes :: proc(virtio: ^Virtio) -> (avail_idx: u16, used_idx: u16, ok: bool) {
	if !virtio.registers.queue_ready {
		return 0, 0, false
	}
	avail_idx = u16(ram_read(virtio, virtio.registers.queue_driver + 2, 2) or_return)
	used_idx = u16(ram_read(virtio, virtio.registers.queue_device + 2, 2) or_return)
	return avail_idx, used_idx, true
}

// Slot `slot` of the available ring: the head of a request.
virtio_avail_entry :: proc(virtio: ^Virtio, slot: u16) -> (head: u16, ok: bool) {
	num := u64(max(virtio.registers.queue_num, 1))
	value := ram_read(virtio, virtio.registers.queue_driver + 4 + 2 * (u64(slot) % num), 2) or_return
	return u16(value), true
}

// Slot `slot` of the used ring: {head, bytes written}.
virtio_used_entry :: proc(virtio: ^Virtio, slot: u16) -> (head: u32, written: u32, ok: bool) {
	num := u64(max(virtio.registers.queue_num, 1))
	at := virtio.registers.queue_device + 4 + 8 * (u64(slot) % num)
	head = u32(ram_read(virtio, at, 4) or_return)
	written = u32(ram_read(virtio, at + 4, 4) or_return)
	return head, written, true
}
