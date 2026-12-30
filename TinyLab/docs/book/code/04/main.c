//[memory]
#include <stdint.h>
#include <stdio.h>

#define RAM_START 0x80000000u
#define RAM_SIZE  (32 * 1024 * 1024)

static uint8_t ram[RAM_SIZE];

// The four bytes at address, as one word: the first is worth the least.
uint32_t read_word(uint32_t address) {
    uint8_t *b = &ram[address - RAM_START];
    return (uint32_t)b[0] | (uint32_t)b[1] << 8 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 24;
}

void write_word(uint32_t address, uint32_t word) {
    uint8_t *b = &ram[address - RAM_START];
    b[0] = (uint8_t)word;
    b[1] = (uint8_t)(word >> 8);
    b[2] = (uint8_t)(word >> 16);
    b[3] = (uint8_t)(word >> 24);
}
//[cpu]
uint32_t x[32];  // the registers
uint32_t pc;     // the address of the next instruction

// x0 is always 0, so a write to it is thrown away.
void set_register(uint32_t r, uint32_t value) {
    if (r != 0) {
        x[r] = value;
    }
}
//[bits]
// `count` bits of an instruction, from bit `first` up.
uint32_t bits(uint32_t inst, uint32_t first, uint32_t count) {
    return (inst >> first) & ((1u << count) - 1);
}
//[number]
// The number in an addi: bits 20 to 31, stretched to 32 bits.
uint32_t number(uint32_t inst) {
    uint32_t n = bits(inst, 20, 12);
    if (n & 0x800) {       // its first bit is 1: below zero
        n |= 0xfffff000;   // so fill the other 20 bits with ones
    }
    return n;
}
//[step]
// Runs one instruction. Returns 0 when the program should stop.
int step(void) {
    uint32_t inst = read_word(pc);         // fetch

    uint32_t opcode = bits(inst, 0, 7);    // decode
    uint32_t rd     = bits(inst, 7, 5);
    uint32_t funct3 = bits(inst, 12, 3);
    uint32_t rs1    = bits(inst, 15, 5);

    if (inst == 0x00100073) {              // ebreak: stop
        return 0;
    }
    if (opcode == 0x13 && funct3 == 0) {   // addi
        set_register(rd, x[rs1] + number(inst));
        pc += 4;
        return 1;
    }
    printf("I don't know instruction 0x%08x, at 0x%08x\n", (unsigned)inst, (unsigned)pc);
    return 0;
}
//[main]
int main(void) {
    uint32_t program[] = {
        0x02a00513,  // addi a0, zero, 42
        0xfff50513,  // addi a0, a0, -1
        0x00100073,  // ebreak
    };
    for (uint32_t i = 0; i < sizeof program / sizeof program[0]; i++) {
        write_word(RAM_START + 4 * i, program[i]);
    }

    pc = RAM_START;
    while (step()) {
    }
    printf("a0 = %d\n", (int)(int32_t)x[10]);
}
