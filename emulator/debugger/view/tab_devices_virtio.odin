package view

import "core:fmt"
import clay "../../vendor/clay-odin"
import rv "../../core"
import devices "../../devices"
import ui "../ui"
import state "../state"

// The Devices tab's virtio section (devices/virtio.odin): every register
// with what its value means, then queue 0 as it is in RAM once the driver
// has set it up: the last request the device did, the next one waiting,
// and the descriptor table:
//
//   status      0x10001070  +0x70  0xf
//   ACKNOWLEDGE DRIVER FEATURES_OK DRIVER_OK: running
//   queue_driver  0x10001090  +0x90  0x80009000
//   available ring: idx 3 (3 requests added; the device has done 3, none waiting)
//   ...
//   last done: read sectors 10-11 (1024 bytes) into 0x87f4a000: status 0, done
//   desc 0  0x80008000  16 bytes  NEXT -> 1
@(private)
virtio_section :: proc(session: ^state.Session, next: state.Memory_Access, last: state.Memory_Access) {
	colors := ui.palette()
	virtio := session.virtio
	registers := virtio.registers
	sectors := devices.virtio_capacity(virtio)
	has_disk := len(virtio.disk) > 0
	disk_text := fmt.tprintf("a disk of %d sectors (%s)", sectors, byte_count_text(u64(len(virtio.disk)))) if has_disk else "no disk attached"
	wrapped_text(
		fmt.tprintf("virtio at 0x%x: the disk (virtio-mmio version 2, as on QEMU): %s. 4-byte registers; the config space any size.", rv.VIRTIO_BASE, disk_text),
		ui.text_config(.Code_Small, colors.accent),
	)
	rows := make([dynamic]ui.Table_Row, context.temp_allocator)
	row :: proc(rows: ^[dynamic]ui.Table_Row, session: ^state.Session, name: string, offset: u64, size: u64, side: Register_Side, value: string, meaning: string, next: state.Memory_Access, last: state.Memory_Access) {
		add_register(rows, session, "virtio", rv.VIRTIO_BASE, size, name, offset, side, true, value, meaning, next, last)
	}
	peeked :: proc(session: ^state.Session, offset: u64) -> string {
		value, _ := rv.machine_peek(&session.machine, rv.VIRTIO_BASE + offset, 4)
		return fmt.tprintf("0x%x", value)
	}

	// Who it is.
	row(&rows, session, "magic", devices.VIRTIO_MMIO_MAGIC, 4, .Load, peeked(session, devices.VIRTIO_MMIO_MAGIC), "\"virt\": a virtio device", next, last)
	row(&rows, session, "version", devices.VIRTIO_MMIO_VERSION, 4, .Load, peeked(session, devices.VIRTIO_MMIO_VERSION), "virtio-mmio version 2 (the modern layout)", next, last)
	row(&rows, session, "device_id", devices.VIRTIO_MMIO_DEVICE_ID, 4, .Load, peeked(session, devices.VIRTIO_MMIO_DEVICE_ID),
		"2: a block device (a disk)" if has_disk else "0: nothing here (no disk attached)", next, last)
	row(&rows, session, "vendor_id", devices.VIRTIO_MMIO_VENDOR_ID, 4, .Load, peeked(session, devices.VIRTIO_MMIO_VENDOR_ID), "\"QEMU\"", next, last)

	// Features.
	word := registers.device_features_sel & 1
	offered := "VERSION_1 (bit 32): the modern interface" if word == 1 else "nothing optional (no read-only flag, no flush, ...)"
	row(&rows, session, "device_features", devices.VIRTIO_MMIO_DEVICE_FEATURES, 4, .Load, peeked(session, devices.VIRTIO_MMIO_DEVICE_FEATURES),
		fmt.tprintf("offered, word %d (bits %d-%d): %s", word, 32 * u32(word), 32 * u32(word) + 31, offered), next, last)
	row(&rows, session, "device_features_sel", devices.VIRTIO_MMIO_DEVICE_FEATURES_SEL, 4, .Both, fmt.tprintf("%d", registers.device_features_sel),
		fmt.tprintf("device_features shows word %d", word), next, last)
	driver_word := registers.driver_features_sel & 1
	row(&rows, session, "driver_features", devices.VIRTIO_MMIO_DRIVER_FEATURES, 4, .Both, fmt.tprintf("0x%x", registers.driver_features[driver_word]),
		features_text(registers.driver_features), next, last)
	row(&rows, session, "driver_features_sel", devices.VIRTIO_MMIO_DRIVER_FEATURES_SEL, 4, .Both, fmt.tprintf("%d", registers.driver_features_sel),
		fmt.tprintf("driver_features writes word %d", driver_word), next, last)

	row(&rows, session, "status", devices.VIRTIO_MMIO_STATUS, 4, .Both, fmt.tprintf("0x%x", registers.status), virtio_status_text(registers.status), next, last)

	// Queue 0.
	queue_zero := registers.queue_sel == 0
	row(&rows, session, "queue_sel", devices.VIRTIO_MMIO_QUEUE_SEL, 4, .Both, fmt.tprintf("%d", registers.queue_sel),
		fmt.tprintf("the queue registers mean queue %d%s", registers.queue_sel, "" if queue_zero else " (there is no such queue)"), next, last)
	row(&rows, session, "queue_num_max", devices.VIRTIO_MMIO_QUEUE_NUM_MAX, 4, .Load, peeked(session, devices.VIRTIO_MMIO_QUEUE_NUM_MAX),
		fmt.tprintf("queue 0 takes up to %d entries", devices.VIRTIO_QUEUE_SIZE) if queue_zero && has_disk else "0: no such queue", next, last)
	row(&rows, session, "queue_num", devices.VIRTIO_MMIO_QUEUE_NUM, 4, .Both, fmt.tprintf("%d", registers.queue_num),
		fmt.tprintf("queue 0 has %d entries", registers.queue_num) if registers.queue_num != 0 else "queue 0's size: not set yet", next, last)
	row(&rows, session, "queue_ready", devices.VIRTIO_MMIO_QUEUE_READY, 4, .Both, "1" if registers.queue_ready else "0",
		"queue 0 is set up: the device reads its rings" if registers.queue_ready else "queue 0 isn't set up", next, last)

	avail_idx, used_idx, rings_ok := devices.virtio_ring_indexes(virtio)
	desc_text := "descriptor table: not set"
	driver_text := "available ring: not set"
	device_text := "used ring: not set"
	if registers.queue_desc != 0 {
		desc_text = fmt.tprintf("descriptor table: %d entries of 16 bytes (address, length, flags, next)", max(registers.queue_num, 1))
	}
	if rings_ok {
		waiting := avail_idx - registers.last_avail
		driver_text = fmt.tprintf("available ring: idx %d (requests added; the device has done %d, %s)",
			avail_idx, registers.last_avail, "none waiting" if waiting == 0 else fmt.tprintf("%d waiting", waiting))
		device_text = fmt.tprintf("used ring: idx %d (requests done)", used_idx)
		if used_idx != 0 {
			if head, written, ok := devices.virtio_used_entry(virtio, used_idx - 1); ok {
				device_text = fmt.tprintf("%s; the last: head %d, %d bytes written", device_text, head, written)
			}
		}
	}
	row(&rows, session, "queue_desc", devices.VIRTIO_MMIO_QUEUE_DESC_LOW, 8, .Both, fmt.tprintf("0x%x", registers.queue_desc), desc_text, next, last)
	row(&rows, session, "queue_driver", devices.VIRTIO_MMIO_QUEUE_DRIVER_LOW, 8, .Both, fmt.tprintf("0x%x", registers.queue_driver), driver_text, next, last)
	row(&rows, session, "queue_device", devices.VIRTIO_MMIO_QUEUE_DEVICE_LOW, 8, .Both, fmt.tprintf("0x%x", registers.queue_device), device_text, next, last)
	row(&rows, session, "queue_notify", devices.VIRTIO_MMIO_QUEUE_NOTIFY, 4, .Store, "-",
		"write 0: do queue 0's new requests, at once", next, last)

	// The interrupt.
	interrupt := "bit 0: the used ring has news: PLIC source 1's line is high" if registers.interrupt_status & 1 != 0 else "nothing to tell: the line is low"
	row(&rows, session, "interrupt_status", devices.VIRTIO_MMIO_INTERRUPT_STATUS, 4, .Load, fmt.tprintf("0x%x", registers.interrupt_status), interrupt, next, last)
	row(&rows, session, "interrupt_ack", devices.VIRTIO_MMIO_INTERRUPT_ACK, 4, .Store, "-", "write interrupt_status's bits back to clear them", next, last)

	row(&rows, session, "capacity", devices.VIRTIO_MMIO_CONFIG, 8, .Load, value_text(sectors),
		fmt.tprintf("config space: the disk's size, %d sectors of 512 bytes", sectors), next, last)

	options := tab_table()
	options.min_columns = {"#99"}
	ui.table(clay.ID("VirtioTable"), rows[:], options)

	if rings_ok {
		virtio_queue_view(session, avail_idx, used_idx)
	}
}

// Queue 0 in RAM: the last request done, the next waiting, and the
// descriptor table.
@(private = "file")
virtio_queue_view :: proc(session: ^state.Session, avail_idx: u16, used_idx: u16) {
	colors := ui.palette()
	virtio := session.virtio
	if used_idx != 0 {
		if head, _, ok := devices.virtio_used_entry(virtio, used_idx - 1); ok {
			if request, request_ok := devices.virtio_request_at(virtio, u16(head)); request_ok {
				wrapped_text(fmt.tprintf("last done: %s", request_text(request)), ui.text_config(.Code_Small, colors.text))
			}
		}
	}
	if last_avail := virtio.registers.last_avail; avail_idx != last_avail {
		if head, ok := devices.virtio_avail_entry(virtio, last_avail); ok {
			if request, request_ok := devices.virtio_request_at(virtio, head); request_ok {
				wrapped_text(fmt.tprintf("next waiting (a notify does it): %s", request_text(request)), ui.text_config(.Code_Small, colors.text))
			}
		}
	}
	rows := make([dynamic]ui.Table_Row, context.temp_allocator)
	for index in 0 ..< u16(virtio.registers.queue_num) {
		descriptor, ok := devices.virtio_descriptor(virtio, index)
		if !ok {
			break
		}
		flags := ""
		if descriptor.flags & devices.VIRTQ_DESC_F_NEXT != 0 {
			flags = "NEXT"
		}
		if descriptor.flags & devices.VIRTQ_DESC_F_WRITE != 0 {
			flags = fmt.tprintf("%s%sWRITE", flags, " " if flags != "" else "")
		}
		next_text := fmt.tprintf("-> %d", descriptor.next) if descriptor.flags & devices.VIRTQ_DESC_F_NEXT != 0 else ""
		append(&rows, ui.Table_Row{
			cells = ui.cells(
				{text = fmt.tprintf("desc %d", index), color = colors.text_dim},
				{text = fmt.tprintf("0x%x", descriptor.address)},
				{text = fmt.tprintf("%d byte%s", descriptor.length, "" if descriptor.length == 1 else "s")},
				{text = flags},
				{text = next_text},
			),
		})
	}
	ui.table(clay.ID("VirtioQueueTable"), rows[:], tab_table())
}

// "read sectors 10-11 (1024 bytes) into 0x87f4a000: status 0, done".
@(private = "file")
request_text :: proc(request: devices.Virtio_Request) -> string {
	sectors := fmt.tprintf("sector %d", request.sector)
	if count := (request.data_length + 511) / 512; count > 1 {
		sectors = fmt.tprintf("sectors %d-%d", request.sector, request.sector + count - 1)
	}
	what := fmt.tprintf("type %d (unsupported)", request.type)
	switch request.type {
	case devices.VIRTIO_BLK_T_IN:
		what = fmt.tprintf("read %s (%d bytes) into 0x%x", sectors, request.data_length, request.data_address)
	case devices.VIRTIO_BLK_T_OUT:
		what = fmt.tprintf("write %d bytes from 0x%x to %s", request.data_length, request.data_address, sectors)
	}
	status := fmt.tprintf("status 0x%x", request.status)
	switch request.status {
	case devices.VIRTIO_BLK_S_OK: status = "status 0, done"
	case devices.VIRTIO_BLK_S_IOERR: status = "status 1, I/O error (past the end of the disk)"
	case devices.VIRTIO_BLK_S_UNSUPP: status = "status 2, unsupported"
	case 0xff: status = "status 0xff: not done yet (xv6 puts 0xff there first)"
	}
	return fmt.tprintf("%s: %s (head %d, %d descriptors)", what, status, request.head, request.descriptors)
}

// The status register's bits, in the order the driver sets them.
@(private = "file")
virtio_status_text :: proc(status: u8) -> string {
	if status == 0 {
		return "0: reset, not set up (the driver starts here)"
	}
	text := ""
	NAMES := [?]struct {
		bit:  u32,
		name: string,
	}{
		{devices.VIRTIO_STATUS_ACKNOWLEDGE, "ACKNOWLEDGE"},
		{devices.VIRTIO_STATUS_DRIVER, "DRIVER"},
		{devices.VIRTIO_STATUS_FEATURES_OK, "FEATURES_OK"},
		{devices.VIRTIO_STATUS_DRIVER_OK, "DRIVER_OK"},
		{devices.VIRTIO_STATUS_NEEDS_RESET, "DEVICE_NEEDS_RESET"},
		{devices.VIRTIO_STATUS_FAILED, "FAILED"},
	}
	for entry in NAMES {
		if u32(status) & entry.bit != 0 {
			text = fmt.tprintf("%s%s%s", text, " " if text != "" else "", entry.name)
		}
	}
	switch {
	case u32(status) & devices.VIRTIO_STATUS_NEEDS_RESET != 0:
		return fmt.tprintf("%s: a broken request stopped the queue (write 0 to reset)", text)
	case u32(status) & devices.VIRTIO_STATUS_FAILED != 0:
		return fmt.tprintf("%s: the driver gave up", text)
	case u32(status) & devices.VIRTIO_STATUS_DRIVER_OK != 0:
		return fmt.tprintf("%s: running", text)
	}
	return fmt.tprintf("%s: setting up", text)
}

// What the driver asked for: "none", "VERSION_1", with any bit not
// offered named (then FEATURES_OK is refused).
@(private = "file")
features_text :: proc(words: [2]u32) -> string {
	offered := devices.VIRTIO_DEVICE_FEATURES
	text := "the driver uses: VERSION_1" if words[1] & 1 != 0 else "the driver uses: none"
	extra := [2]u32{words[0] & ~offered[0], words[1] & ~offered[1]}
	if extra[0] != 0 || extra[1] != 0 {
		text = fmt.tprintf("%s, and bits not offered (0x%x_%08x): FEATURES_OK refused", text, extra[1], extra[0])
	}
	return text
}

// "4 KiB", "2 MiB", "700 bytes".
@(private = "file")
byte_count_text :: proc(count: u64) -> string {
	switch {
	case count >= 1 << 20 && count % (1 << 20) == 0:
		return fmt.tprintf("%d MiB", count >> 20)
	case count >= 1 << 10 && count % (1 << 10) == 0:
		return fmt.tprintf("%d KiB", count >> 10)
	}
	return fmt.tprintf("%d bytes", count)
}
