# Makes the EXPANSIONS table in compressed_test.odin: each compressed
# instruction and the 4-byte one it stands for, both assembled by GNU as.
# The pairs below are written by hand; as refuses a c. form that can't be
# encoded, so a wrong pair fails here. Run from anywhere:
#
#   python3 unit_tests/compressed_vectors.py > table.txt
#
# then paste table.txt into EXPANSIONS.
import subprocess, re, sys
pairs = """c.addi4spn s0, sp, 16 | addi s0, sp, 16
c.addi4spn a5, sp, 1020 | addi a5, sp, 1020
c.lw a0, 4(s1) | lw a0, 4(s1)
c.lw a5, 124(a4) | lw a5, 124(a4)
c.ld a0, 8(s1) | ld a0, 8(s1)
c.ld a5, 248(a4) | ld a5, 248(a4)
c.sw a0, 4(s1) | sw a0, 4(s1)
c.sw a5, 124(a4) | sw a5, 124(a4)
c.sd a0, 8(s1) | sd a0, 8(s1)
c.sd a5, 248(a4) | sd a5, 248(a4)
c.nop | addi zero, zero, 0
c.addi a0, 1 | addi a0, a0, 1
c.addi t0, -32 | addi t0, t0, -32
c.addi t0, 31 | addi t0, t0, 31
c.addiw a0, 1 | addiw a0, a0, 1
c.addiw a1, -1 | addiw a1, a1, -1
c.li a0, 0 | addi a0, zero, 0
c.li t1, -32 | addi t1, zero, -32
c.li t1, 31 | addi t1, zero, 31
c.addi16sp sp, -64 | addi sp, sp, -64
c.addi16sp sp, 496 | addi sp, sp, 496
c.addi16sp sp, -512 | addi sp, sp, -512
c.lui a0, 1 | lui a0, 1
c.lui s1, 0xfffff | lui s1, 0xfffff
c.lui t2, 31 | lui t2, 31
c.lui t2, 0xfffe0 | lui t2, 0xfffe0
c.srli a0, 1 | srli a0, a0, 1
c.srli s1, 63 | srli s1, s1, 63
c.srai a0, 3 | srai a0, a0, 3
c.srai a5, 32 | srai a5, a5, 32
c.andi a0, -1 | andi a0, a0, -1
c.andi s0, 15 | andi s0, s0, 15
c.sub a0, a1 | sub a0, a0, a1
c.xor s0, a5 | xor s0, s0, a5
c.or a2, a3 | or a2, a2, a3
c.and a4, s1 | and a4, a4, s1
c.subw a0, a1 | subw a0, a0, a1
c.addw a5, a4 | addw a5, a5, a4
c.j .+64 | jal zero, .+64
c.j .-2048 | jal zero, .-2048
c.j .+2046 | jal zero, .+2046
c.beqz a0, .+16 | beq a0, zero, .+16
c.beqz s1, .-256 | beq s1, zero, .-256
c.bnez a5, .+254 | bne a5, zero, .+254
c.slli a0, 1 | slli a0, a0, 1
c.slli t6, 63 | slli t6, t6, 63
c.lwsp a0, 0(sp) | lw a0, 0(sp)
c.lwsp ra, 252(sp) | lw ra, 252(sp)
c.ldsp a0, 0(sp) | ld a0, 0(sp)
c.ldsp ra, 504(sp) | ld ra, 504(sp)
c.jr a0 | jalr zero, 0(a0)
c.jr ra | jalr zero, 0(ra)
c.mv a0, a1 | add a0, zero, a1
c.ebreak | ebreak
c.jalr a5 | jalr ra, 0(a5)
c.add a0, a1 | add a0, a0, a1
c.add t0, t6 | add t0, t0, t6
c.swsp a0, 0(sp) | sw a0, 0(sp)
c.swsp ra, 252(sp) | sw ra, 252(sp)
c.sdsp a0, 0(sp) | sd a0, 0(sp)
c.sdsp ra, 504(sp) | sd ra, 504(sp)"""
pairs = [tuple(x.strip() for x in line.split("|")) for line in pairs.splitlines()]
src = ".text\n"
for c, full in pairs:
    src += "  .option rvc\n  " + c + "\n  .option norvc\n  " + full + "\n"
open("/tmp/cgen.s", "w").write(src)
subprocess.run(["riscv64-elf-as", "-march=rv64imac_zicsr", "-o", "/tmp/cgen.o", "/tmp/cgen.s"], check=True)
dump = subprocess.run(["riscv64-elf-objdump", "-d", "/tmp/cgen.o"], capture_output=True, text=True, check=True).stdout
words = re.findall(r"^\s*[0-9a-f]+:\s+([0-9a-f]{4}|[0-9a-f]{8})\s", dump, re.M)
assert len(words) == 2 * len(pairs), (len(words), len(pairs))
for i, (c, full) in enumerate(pairs):
    cw, fw = words[2 * i], words[2 * i + 1]
    assert len(cw) == 4 and len(fw) == 8, (c, cw, fw)
    print('\t{0x%s, 0x%s, "%s"},' % (cw, fw, c))
