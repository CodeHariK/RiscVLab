//[memory]
package main

import "core:fmt"

RAM_START :: u32(0x80000000)
RAM_SIZE  :: 32 * 1024 * 1024

ram: [RAM_SIZE]u8

// The four bytes at address, as one word: the first is worth the least.
read_word :: proc(address: u32) -> u32 {
	b := ram[address - RAM_START:]
	return u32(b[0]) | u32(b[1]) << 8 | u32(b[2]) << 16 | u32(b[3]) << 24
}

write_word :: proc(address: u32, word: u32) {
	b := ram[address - RAM_START:]
	b[0] = u8(word)
	b[1] = u8(word >> 8)
	b[2] = u8(word >> 16)
	b[3] = u8(word >> 24)
}
//[cpu]
x:  [32]u32 // the registers
pc: u32     // the address of the next instruction

// x0 is always 0, so a write to it is thrown away.
set_register :: proc(r: u32, value: u32) {
	if r != 0 {
		x[r] = value
	}
}
//[bits]
// `count` bits of an instruction, from bit `first` up.
bits :: proc(inst: u32, first: u32, count: u32) -> u32 {
	return (inst >> first) & ((1 << count) - 1)
}
//[number]
// The number in an addi: bits 20 to 31, stretched to 32 bits.
number :: proc(inst: u32) -> u32 {
	n := bits(inst, 20, 12)
	if n & 0x800 != 0 {    // its first bit is 1: below zero
		n |= 0xfffff000    // so fill the other 20 bits with ones
	}
	return n
}
//[step]
// Runs one instruction. Returns false when the program should stop.
step :: proc() -> bool {
	inst := read_word(pc)         // fetch

	opcode := bits(inst, 0, 7)    // decode
	rd     := bits(inst, 7, 5)
	funct3 := bits(inst, 12, 3)
	rs1    := bits(inst, 15, 5)

	if inst == 0x00100073 {               // ebreak: stop
		return false
	}
	if opcode == 0x13 && funct3 == 0 {    // addi
		set_register(rd, x[rs1] + number(inst))
		pc += 4
		return true
	}
	fmt.printfln("I don't know instruction 0x%08x, at 0x%08x", inst, pc)
	return false
}
//[main]
main :: proc() {
	program := []u32{
		0x02a00513, // addi a0, zero, 42
		0xfff50513, // addi a0, a0, -1
		0x00100073, // ebreak
	}
	for word, i in program {
		write_word(RAM_START + 4 * u32(i), word)
	}

	pc = RAM_START
	for step() {
	}
	fmt.println("a0 =", i32(x[10]))
}
