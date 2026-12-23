# TinyLab: the machine (an emulator in Odin) and its test programs.
#
#   make         build the emulator -> build/tinyemu
#   make debugger  build the debugger -> build/tinydbg
#                  (build/tinydbg build/tests/t3b_trap.elf)
#   make debugui   build the debugger and the test programs, and open it
#                  (the last program, or PROGRAM=build/tests/t4c_echo.elf)
#   make check   build the emulator, the debugger and the test programs
#                (tests/*.s), check each one's
#                output against its "# expect:" lines, and compare the
#                disassembler with objdump's on each
#
# machine/ is the machine itself (package machine, no files or terminal);
# cli/ is tinyemu, the command-line front end; debugger/ is tinydbg, the
# debugger window (it uses RiscVLab's debugger/ui package, and Clay from
# ../emulator/vendor).

ODIN    ?= odin
CROSS   ?= riscv64-elf-
BUILD   := build
EMU     := $(BUILD)/tinyemu

# The test programs: RV32IM + Zicsr ELF files, linked by tests/link.ld to start
# at RAM_BASE (0x80000000). -g puts the line table in the ELF, and
# tests/elf_lines.sh turns it into a .lines file next to it, for the
# debugger's Source tab (the code itself is the same).
ARCH    := -march=rv32im_zicsr -mabi=ilp32
TESTS   := $(filter-out tests/crt0.s,$(wildcard tests/*.s)) $(wildcard tests/*.c)
TEST_ELFS := $(addprefix $(BUILD)/,$(addsuffix .elf,$(basename $(TESTS))))

# The disk image the disk tests use (# args: --disk build/tests/disk.img):
# a block per line of tests/disk.txt, each padded to 1024 bytes with
# zeros. Built, so no binary file is kept in git.
TEST_DISK := $(BUILD)/tests/disk.img

# The C test programs (K0): C on the bare machine, no OS. gcc -O0 keeps
# every variable on the stack and every call a real call, so each step
# in the debugger matches a line of C. crt0.s runs first and calls main;
# libgcc has what RV32IM lacks (64-bit division, ...), if a program
# needs it. A program whose name ends in _o1 or _o2 is built with -O1 or
# -O2 instead, to compare (k0c_fib_o1).
CFLAGS  := $(ARCH) -g -ffreestanding -nostdlib -Wall
LIBGCC  := $(shell $(CROSS)gcc $(ARCH) -print-libgcc-file-name)

.PHONY: all check debugger debugui clean

all: $(EMU)

$(EMU): $(wildcard machine/*.odin cli/*.odin)
	@mkdir -p $(BUILD)
	$(ODIN) build cli -out:$@ -vet -debug

DBG     := $(BUILD)/tinydbg

debugger: $(DBG)

# The test programs too, for its Programs window.
debugui: $(DBG) $(TEST_ELFS) $(TEST_DISK)
	./$(DBG) $(PROGRAM)

$(DBG): $(wildcard machine/*.odin debugger/*.odin ../emulator/debugger/ui/*.odin)
	@mkdir -p $(BUILD)
	$(ODIN) build debugger -out:$@ -vet -debug

$(BUILD)/tests/%.elf: tests/%.s tests/link.ld tests/elf_lines.sh
	@mkdir -p $(BUILD)/tests
	$(CROSS)as $(ARCH) -g $< -o $(BUILD)/tests/$*.o
	$(CROSS)ld -m elf32lriscv -T tests/link.ld $(BUILD)/tests/$*.o -o $@
	OBJDUMP=$(CROSS)objdump sh tests/elf_lines.sh $@ $< > $(BUILD)/tests/$*.lines

$(BUILD)/tests/crt0.o: tests/crt0.s
	@mkdir -p $(BUILD)/tests
	$(CROSS)as $(ARCH) $< -o $@

$(BUILD)/tests/%.elf: tests/%.c $(BUILD)/tests/crt0.o tests/link.ld tests/elf_lines.sh
	@mkdir -p $(BUILD)/tests
	$(CROSS)gcc $(CFLAGS) $(if $(filter %_o1,$*),-O1,$(if $(filter %_o2,$*),-O2,-O0)) -c $< -o $(BUILD)/tests/$*.o
	$(CROSS)ld -m elf32lriscv -T tests/link.ld $(BUILD)/tests/crt0.o $(BUILD)/tests/$*.o $(LIBGCC) -o $@
	OBJDUMP=$(CROSS)objdump sh tests/elf_lines.sh $@ $< > $(BUILD)/tests/$*.lines

$(TEST_DISK): tests/disk.txt tests/make_disk.sh
	@mkdir -p $(BUILD)/tests
	sh tests/make_disk.sh tests/disk.txt $@

check: $(EMU) $(DBG) $(TEST_ELFS) $(TEST_DISK)
	@sh tests/check.sh $(EMU) $(BUILD)/tests $(TESTS)
	@sh tests/compare_disasm.sh $(EMU) $(CROSS)objdump $(TEST_ELFS)

clean:
	rm -rf $(BUILD)
