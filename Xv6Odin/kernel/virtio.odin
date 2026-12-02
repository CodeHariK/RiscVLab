package kernel

// The virtio MMIO interface: xv6's kernel/virtio.h. The registers of a
// virtio device at VIRTIO0 and the queue structures the driver and the
// device share in memory (the virtio spec, version 1.1; docs: virtio).

// Registers, as offsets from VIRTIO0, each 32 bits.
VIRTIO_MMIO_MAGIC_VALUE :: 0x000 // 0x74726976 ("virt")
VIRTIO_MMIO_VERSION :: 0x004 // 2
VIRTIO_MMIO_DEVICE_ID :: 0x008 // the device type: 1 network, 2 disk
VIRTIO_MMIO_VENDOR_ID :: 0x00c // 0x554d4551 ("QEMU")
VIRTIO_MMIO_DEVICE_FEATURES :: 0x010
VIRTIO_MMIO_DRIVER_FEATURES :: 0x020
VIRTIO_MMIO_QUEUE_SEL :: 0x030 // the queue the next registers are about
VIRTIO_MMIO_QUEUE_NUM_MAX :: 0x034 // its largest size
VIRTIO_MMIO_QUEUE_NUM :: 0x038 // its size
VIRTIO_MMIO_QUEUE_READY :: 0x044
VIRTIO_MMIO_QUEUE_NOTIFY :: 0x050 // "there is work in this queue"
VIRTIO_MMIO_INTERRUPT_STATUS :: 0x060
VIRTIO_MMIO_INTERRUPT_ACK :: 0x064
VIRTIO_MMIO_STATUS :: 0x070
VIRTIO_MMIO_QUEUE_DESC_LOW :: 0x080 // the descriptor table's physical address
VIRTIO_MMIO_QUEUE_DESC_HIGH :: 0x084
VIRTIO_MMIO_DRIVER_DESC_LOW :: 0x090 // the available ring's
VIRTIO_MMIO_DRIVER_DESC_HIGH :: 0x094
VIRTIO_MMIO_DEVICE_DESC_LOW :: 0x0a0 // the used ring's
VIRTIO_MMIO_DEVICE_DESC_HIGH :: 0x0a4

// Status bits.
VIRTIO_CONFIG_S_ACKNOWLEDGE :: 1
VIRTIO_CONFIG_S_DRIVER :: 2
VIRTIO_CONFIG_S_DRIVER_OK :: 4
VIRTIO_CONFIG_S_FEATURES_OK :: 8

// Feature bits the driver turns off.
VIRTIO_BLK_F_RO :: 5 // the disk is read-only
VIRTIO_BLK_F_SCSI :: 7 // SCSI commands
VIRTIO_BLK_F_FLUSH :: 9 // the flush command
VIRTIO_BLK_F_CONFIG_WCE :: 11 // write-back mode
VIRTIO_BLK_F_MQ :: 12 // more than one queue
VIRTIO_F_ANY_LAYOUT :: 27
VIRTIO_RING_F_INDIRECT_DESC :: 28
VIRTIO_RING_F_EVENT_IDX :: 29

// Descriptors in the queue; a power of two.
NUM :: 8

// A descriptor: one piece of memory the device reads or writes.
Virtq_Desc :: struct {
	addr:  u64,
	len:   u32,
	flags: u16,
	next:  u16,
}
VRING_DESC_F_NEXT :: 1 // chained with the descriptor `next`
VRING_DESC_F_WRITE :: 2 // the device writes it (else reads it)

// The available ring: the driver puts the first descriptor of each
// request here.
Virtq_Avail :: struct {
	flags:  u16, // always zero
	idx:    u16, // the driver writes ring[idx % NUM] next
	ring:   [NUM]u16,
	unused: u16,
}

// The used ring: the device puts each request it has finished here.
Virtq_Used_Elem :: struct {
	id:  u32, // the first descriptor of the finished request
	len: u32,
}

Virtq_Used :: struct {
	flags: u16, // always zero
	idx:   u16, // the device adds 1 for each ring entry it writes
	ring:  [NUM]Virtq_Used_Elem,
}

// A disk request's first descriptor: what to do and where.
VIRTIO_BLK_T_IN :: 0 // read the disk
VIRTIO_BLK_T_OUT :: 1 // write the disk

Virtio_Blk_Req :: struct {
	type:     u32, // VIRTIO_BLK_T_IN or _OUT
	reserved: u32,
	sector:   u64, // in 512-byte sectors
}
