package machine

// The disk (docs/machine.md: Disk): 1024-byte blocks, copied straight
// between the disk and RAM. The program says which block (BLOCK), where
// in RAM (ADDR: a physical address; the disk doesn't go through the page
// table, as a real disk's DMA doesn't) and what to do (COMMAND: 1 read
// the block into RAM, 2 write RAM to the block). The disk is busy for
// DISK_DELAY steps, then does it all at once and sets DONE; ACK turns
// DONE off. While DONE is on, the disk's bit in the interrupt controller
// is pending (so with it enabled, the disk interrupts), and wfi waits
// for a running command to finish (interrupts.odin). So a driver that reads its buffer before DONE sees the old
// bytes: it must wait.
//
// A command that can't be done (a block past the end, a buffer not all
// in RAM, no disk at all) finishes the same way, with ERROR set too, and
// copies nothing. A command while BUSY is ignored.
//
// The disk's bytes are the machine's own copy of the image the front end
// gives it (machine_load): a run never changes the image file, so every
// run, and the debugger's replay, starts from the same disk.
//
// Each register is reached at its own offset, with a load or store of any
// size. A read of a write-only register gives 0 and a write to a
// read-only one does nothing (as the UART's); an offset with no register
// is a fault.

DISK_BASE :: u32(0xF000_3000)
DISK_BLOCK_SIZE :: u32(1024) // the size xv6's file system uses
DISK_DELAY :: u64(100) // steps a command takes

DISK_BLOCK :: 0x00 // read / write: the block number
DISK_ADDR :: 0x04 // read / write: the buffer's physical address in RAM
DISK_COMMAND :: 0x08 // write: 1 read, 2 write
DISK_STATUS :: 0x0C // read: DISK_BUSY, DISK_DONE, DISK_ERROR
DISK_ACK :: 0x10 // write (any value): DONE off
DISK_SIZE :: 0x14 // read: the disk's size in blocks

DISK_READ :: 1 // COMMAND: the block into RAM
DISK_WRITE :: 2 // COMMAND: RAM into the block

DISK_BUSY :: u32(1 << 0) // a command is running
DISK_DONE :: u32(1 << 1) // a command finished (until ACK)
DISK_ERROR :: u32(1 << 2) // the last one couldn't be done

// The disk's state. The running command keeps its own block and address:
// changing BLOCK or ADDR while it runs doesn't change what it does.
Disk :: struct {
	data:    []u8, // the blocks (the image, padded to a whole block)
	block:   u32, // BLOCK
	addr:    u32, // ADDR
	status:  u32, // STATUS
	command: u32, // the running command (while BUSY)
	from:    u32, // its block
	buffer:  u32, // its buffer
	done_at: u64, // the time it finishes
}

disk: Disk

// A new disk holding `image` (nil: no disk), registers 0.
disk_reset :: proc(image: []u8) {
	delete(disk.data)
	blocks := (u32(len(image)) + DISK_BLOCK_SIZE - 1) / DISK_BLOCK_SIZE
	disk = {data = make([]u8, blocks * DISK_BLOCK_SIZE)}
	copy(disk.data, image)
}

disk_blocks :: proc() -> u32 {
	return u32(len(disk.data)) / DISK_BLOCK_SIZE
}

disk_load :: proc(offset: u32) -> (value: u32, ok: bool) {
	path_push(.Disk_Load)
	switch offset {
	case DISK_BLOCK:
		return disk.block, true
	case DISK_ADDR:
		return disk.addr, true
	case DISK_STATUS:
		return disk.status, true
	case DISK_SIZE:
		return disk_blocks(), true
	case DISK_COMMAND, DISK_ACK:
		return 0, true // write-only
	}
	return 0, false
}

disk_store :: proc(offset: u32, value: u32) -> bool {
	path_push(.Disk_Store)
	switch offset {
	case DISK_BLOCK:
		disk.block = value
	case DISK_ADDR:
		disk.addr = value
	case DISK_COMMAND:
		if disk.status & DISK_BUSY != 0 || (value != DISK_READ && value != DISK_WRITE) {
			return true // busy, or not a command: ignored
		}
		disk.command = value
		disk.from = disk.block
		disk.buffer = disk.addr
		disk.status = DISK_BUSY // (DONE and ERROR of the last one: off)
		disk.done_at = cpu.time + DISK_DELAY
	case DISK_ACK:
		disk.status &~= DISK_DONE
	case DISK_STATUS, DISK_SIZE:
		// read-only: a write does nothing
	case:
		return false
	}
	return true
}

// At each step: a running command whose time has come is done now.
disk_tick :: proc() {
	if disk.status & DISK_BUSY == 0 || cpu.time < disk.done_at {
		return
	}
	path_push(.Disk_Tick)
	disk.status = DISK_DONE
	if disk.from >= disk_blocks() || !in_ram(disk.buffer, DISK_BLOCK_SIZE) {
		disk.status |= DISK_ERROR // nothing copied
		return
	}
	block := disk.data[disk.from * DISK_BLOCK_SIZE:][:DISK_BLOCK_SIZE]
	memory := ram[disk.buffer - RAM_BASE:][:DISK_BLOCK_SIZE]
	if disk.command == DISK_READ {
		copy(memory, block)
	} else {
		copy(block, memory)
	}
}
