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
//[arithmetic]
// The answer to `a` and `b`: funct3 says which operation. `other` picks
// the second one where two share a funct3: subtract, and shift right
// with copies of the first bit.
uint32_t arithmetic(uint32_t funct3, uint32_t other, uint32_t a, uint32_t b) {
    uint32_t places = b & 31;  // a shift uses only the last 5 bits of b
    switch (funct3) {
    case 0: return other ? a - b : a + b;            // sub, add
    case 1: return a << places;                      // sll
    case 2: return (int32_t)a < (int32_t)b ? 1 : 0;  // slt, below zero allowed
    case 3: return a < b ? 1 : 0;                    // sltu, 0 and up
    case 4: return a ^ b;                            // xor
    case 5: return other ? (uint32_t)((int32_t)a >> places) : a >> places;  // sra, srl
    case 6: return a | b;                            // or
    default: return a & b;                           // and
    }
}
//[step]
int unknown(uint32_t inst) {
    printf("I don't know instruction 0x%08x, at 0x%08x\n", (unsigned)inst, (unsigned)pc);
    return 0;
}

// Runs one instruction. Returns 0 when the program should stop.
int step(void) {
    uint32_t inst = read_word(pc);         // fetch

    uint32_t opcode = bits(inst, 0, 7);    // decode
    uint32_t rd     = bits(inst, 7, 5);
    uint32_t funct3 = bits(inst, 12, 3);
    uint32_t rs1    = bits(inst, 15, 5);
    uint32_t rs2    = bits(inst, 20, 5);
    uint32_t funct7 = bits(inst, 25, 7);

    if (inst == 0x00100073) {              // ebreak: stop
        return 0;
    }
    switch (opcode) {                      // execute
    case 0x13: {                           // a register and a number
        uint32_t other = funct3 == 5 && funct7 == 0x20;
        set_register(rd, arithmetic(funct3, other, x[rs1], number(inst)));
        break;
    }
    case 0x33:                             // two registers
        if (funct7 != 0 && funct7 != 0x20) {
            return unknown(inst);
        }
        set_register(rd, arithmetic(funct3, funct7 == 0x20, x[rs1], x[rs2]));
        break;
    case 0x37:                             // lui: the top 20 bits
        set_register(rd, inst & 0xfffff000);
        break;
    default:
        return unknown(inst);
    }
    pc += 4;
    return 1;
}
//[registers]
const char *names[32] = {
    "zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0", "s1", "a0",
    "a1", "a2", "a3", "a4", "a5", "a6", "a7", "s2", "s3", "s4", "s5",
    "s6", "s7", "s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6",
};

// Every register that isn't 0.
void print_registers(void) {
    for (int i = 0; i < 32; i++) {
        if (x[i] != 0) {
            printf("%-4s 0x%08x  %d\n", names[i], (unsigned)x[i], (int)(int32_t)x[i]);
        }
    }
}
//[main]
int main(void) {
    uint32_t program[] = {
        0x00700513,  // addi a0, zero, 7
        0x00351593,  // slli a1, a0, 3
        0x00151613,  // slli a2, a0, 1
        0x00c586b3,  // add  a3, a1, a2
        0x40d50733,  // sub  a4, a0, a3
        0x40375793,  // srai a5, a4, 3
        0x00a728b3,  // slt  a7, a4, a0
        0x12345837,  // lui  a6, 0x12345
        0x67880813,  // addi a6, a6, 0x678
        0x00100073,  // ebreak
    };
    for (uint32_t i = 0; i < sizeof program / sizeof program[0]; i++) {
        write_word(RAM_START + 4 * i, program[i]);
    }

    pc = RAM_START;
    while (step()) {
    }
    print_registers();
}
