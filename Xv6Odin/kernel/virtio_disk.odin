package kernel

import "base:intrinsics"
import "base:runtime"

// The driver for the virtio disk: xv6's kernel/virtio_disk.c. A request
// is a chain of three descriptors (the command, the block's data, a byte
// of status); the driver puts its first one in the available ring and
// notifies the device, then sleeps until the device's interrupt says it
// is in the used ring.

// A register.
virtio_reg :: #force_inline proc "contextless" (r: uintptr) -> ^u32 {
	return (^u32)(VIRTIO0 + r)
}

virtio_read :: #force_inline proc "contextless" (r: uintptr) -> u32 {
	return intrinsics.volatile_load(virtio_reg(r))
}

virtio_write :: #force_inline proc "contextless" (r: uintptr, value: u32) {
	intrinsics.volatile_store(virtio_reg(r), value)
}

disk: struct {
	// NUM descriptors, the available ring and the used ring: a page each,
	// shared with the device.
	desc:     ^[NUM]Virtq_Desc,
	avail:    ^Virtq_Avail,
	used:     ^Virtq_Used,

	// The driver's own bookkeeping.
	free:     [NUM]bool, // is a descriptor free?
	used_idx: u16, // how far the driver has looked in the used ring

	// The request each chain carries, by its first descriptor, for the
	// interrupt: the Buf, and the status byte the device writes.
	info:     [NUM]struct {
		b:      ^Buf,
		status: u8,
	},

	// The commands, one per descriptor for simplicity.
	ops:      [NUM]Virtio_Blk_Req,
	lock:     Spinlock,
}

virtio_disk_init :: proc() {
	initlock(&disk.lock, "virtio_disk")

	if virtio_read(VIRTIO_MMIO_MAGIC_VALUE) != 0x74726976 ||
	   virtio_read(VIRTIO_MMIO_VERSION) != 2 ||
	   virtio_read(VIRTIO_MMIO_DEVICE_ID) != 2 ||
	   virtio_read(VIRTIO_MMIO_VENDOR_ID) != 0x554d4551 {
		panic("could not find virtio disk")
	}

	// Reset the device, then say it has been seen, and that there is a
	// driver for it.
	status: u32 = 0
	virtio_write(VIRTIO_MMIO_STATUS, status)
	status |= VIRTIO_CONFIG_S_ACKNOWLEDGE
	virtio_write(VIRTIO_MMIO_STATUS, status)
	status |= VIRTIO_CONFIG_S_DRIVER
	virtio_write(VIRTIO_MMIO_STATUS, status)

	// The features: all the device offers but these.
	features := virtio_read(VIRTIO_MMIO_DEVICE_FEATURES)
	features &~= 1 << VIRTIO_BLK_F_RO
	features &~= 1 << VIRTIO_BLK_F_SCSI
	features &~= 1 << VIRTIO_BLK_F_FLUSH
	features &~= 1 << VIRTIO_BLK_F_CONFIG_WCE
	features &~= 1 << VIRTIO_BLK_F_MQ
	features &~= 1 << VIRTIO_F_ANY_LAYOUT
	features &~= 1 << VIRTIO_RING_F_EVENT_IDX
	features &~= 1 << VIRTIO_RING_F_INDIRECT_DESC
	virtio_write(VIRTIO_MMIO_DRIVER_FEATURES, features)

	// Done choosing; the device must agree.
	status |= VIRTIO_CONFIG_S_FEATURES_OK
	virtio_write(VIRTIO_MMIO_STATUS, status)
	status = virtio_read(VIRTIO_MMIO_STATUS)
	if status & VIRTIO_CONFIG_S_FEATURES_OK == 0 {
		panic("virtio disk FEATURES_OK unset")
	}

	// Queue 0: not in use yet, and big enough.
	virtio_write(VIRTIO_MMIO_QUEUE_SEL, 0)
	if virtio_read(VIRTIO_MMIO_QUEUE_READY) != 0 {
		panic("virtio disk should not be ready")
	}
	max := virtio_read(VIRTIO_MMIO_QUEUE_NUM_MAX)
	if max == 0 {
		panic("virtio disk has no queue 0")
	}
	if max < NUM {
		panic("virtio disk max queue too short")
	}

	// Its memory: a zeroed page each.
	disk.desc = (^[NUM]Virtq_Desc)(kalloc())
	disk.avail = (^Virtq_Avail)(kalloc())
	disk.used = (^Virtq_Used)(kalloc())
	if disk.desc == nil || disk.avail == nil || disk.used == nil {
		panic("virtio disk kalloc")
	}
	runtime.memset(disk.desc, 0, PGSIZE)
	runtime.memset(disk.avail, 0, PGSIZE)
	runtime.memset(disk.used, 0, PGSIZE)

	// Its size and physical addresses (the kernel's are the same).
	virtio_write(VIRTIO_MMIO_QUEUE_NUM, NUM)
	virtio_write(VIRTIO_MMIO_QUEUE_DESC_LOW, u32(uintptr(disk.desc)))
	virtio_write(VIRTIO_MMIO_QUEUE_DESC_HIGH, u32(uintptr(disk.desc) >> 32))
	virtio_write(VIRTIO_MMIO_DRIVER_DESC_LOW, u32(uintptr(disk.avail)))
	virtio_write(VIRTIO_MMIO_DRIVER_DESC_HIGH, u32(uintptr(disk.avail) >> 32))
	virtio_write(VIRTIO_MMIO_DEVICE_DESC_LOW, u32(uintptr(disk.used)))
	virtio_write(VIRTIO_MMIO_DEVICE_DESC_HIGH, u32(uintptr(disk.used) >> 32))
	virtio_write(VIRTIO_MMIO_QUEUE_READY, 1)

	for &free in disk.free {
		free = true
	}

	// Ready. (plicinit and devintr handle its interrupts: VIRTIO0_IRQ.)
	status |= VIRTIO_CONFIG_S_DRIVER_OK
	virtio_write(VIRTIO_MMIO_STATUS, status)
}

// A free descriptor, now taken; -1 if there is none.
alloc_desc :: proc() -> int {
	for i in 0 ..< NUM {
		if disk.free[i] {
			disk.free[i] = false
			return i
		}
	}
	return -1
}

// Frees descriptor i, and wakes a request waiting for one.
free_desc :: proc(i: int) {
	if i >= NUM {
		panic("free_desc 1")
	}
	if disk.free[i] {
		panic("free_desc 2")
	}
	disk.desc[i] = {}
	disk.free[i] = true
	wakeup(&disk.free[0])
}

// Frees the chain starting at descriptor i.
free_chain :: proc(i: int) {
	i := i
	for {
		flags := disk.desc[i].flags
		next := int(disk.desc[i].next)
		free_desc(i)
		if flags & VRING_DESC_F_NEXT == 0 {
			break
		}
		i = next
	}
}

// Three free descriptors (not necessarily next to each other), or none:
// ok is false.
alloc3_desc :: proc() -> (idx: [3]int, ok: bool) {
	for i in 0 ..< 3 {
		idx[i] = alloc_desc()
		if idx[i] < 0 {
			for j in 0 ..< i {
				free_desc(idx[j])
			}
			return idx, false
		}
	}
	return idx, true
}

// Reads block b.blockno into b.data, or (`write`) writes b.data to it,
// sleeping until the disk is done.
virtio_disk_rw :: proc(b: ^Buf, write: bool) {
	sector := u64(b.blockno) * (BSIZE / 512)

	acquire(&disk.lock)

	// Three descriptors, waiting for them if they are all in use.
	idx: [3]int
	for {
		ok: bool
		idx, ok = alloc3_desc()
		if ok {
			break
		}
		sleep_prepare(&disk.free[0])
		release(&disk.lock)
		sleep()
		acquire(&disk.lock)
	}

	// 1: the command.
	buf0 := &disk.ops[idx[0]]
	buf0.type = VIRTIO_BLK_T_OUT if write else VIRTIO_BLK_T_IN
	buf0.reserved = 0
	buf0.sector = sector
	disk.desc[idx[0]] = {
		addr  = u64(uintptr(buf0)),
		len   = size_of(Virtio_Blk_Req),
		flags = VRING_DESC_F_NEXT,
		next  = u16(idx[1]),
	}

	// 2: the data: the device reads it for a write, writes it for a read.
	disk.desc[idx[1]] = {
		addr  = u64(uintptr(&b.data)),
		len   = BSIZE,
		flags = (0 if write else VRING_DESC_F_WRITE) | VRING_DESC_F_NEXT,
		next  = u16(idx[2]),
	}

	// 3: the status byte the device writes: 0 is success.
	disk.info[idx[0]].status = 0xff
	disk.desc[idx[2]] = {
		addr  = u64(uintptr(&disk.info[idx[0]].status)),
		len   = 1,
		flags = VRING_DESC_F_WRITE,
		next  = 0,
	}

	// For the interrupt: which Buf.
	b.disk = true
	disk.info[idx[0]].b = b

	// The chain's first descriptor into the available ring, then the
	// ring's index on (not % NUM), then tell the device (queue 0).
	disk.avail.ring[disk.avail.idx % NUM] = u16(idx[0])
	io_fence()
	disk.avail.idx += 1
	io_fence()
	virtio_write(VIRTIO_MMIO_QUEUE_NOTIFY, 0)

	// Sleep until virtio_disk_intr says it is done.
	for intrinsics.volatile_load(&b.disk) {
		sleep_prepare(b)
		release(&disk.lock)
		sleep()
		acquire(&disk.lock)
	}

	disk.info[idx[0]].b = nil
	free_chain(idx[0])
	release(&disk.lock)
}

// The disk's interrupt (devintr): requests are done.
virtio_disk_intr :: proc() {
	acquire(&disk.lock)

	// Acknowledge it, so the device may interrupt again. It may add more
	// to the used ring meanwhile: they are seen here or at the next
	// interrupt.
	virtio_write(VIRTIO_MMIO_INTERRUPT_ACK, virtio_read(VIRTIO_MMIO_INTERRUPT_STATUS) & 0x3)
	io_fence()

	// Each new entry in the used ring is a finished request.
	for disk.used_idx != intrinsics.volatile_load(&disk.used.idx) {
		io_fence()
		id := disk.used.ring[disk.used_idx % NUM].id
		if intrinsics.volatile_load(&disk.info[id].status) != 0 {
			panic("virtio_disk_intr status")
		}
		b := disk.info[id].b
		b.disk = false // the disk is done with it
		wakeup(b)
		disk.used_idx += 1
	}
	release(&disk.lock)
}
