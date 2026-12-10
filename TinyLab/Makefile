# TinyLab: the machine (an emulator in Odin) and its test programs.
#
#   make         build the emulator -> build/tinyemu
#   make check   build the test programs (tests/*.s), check each one's
#                output against its "# expect:" lines, and compare the
#                disassembler with objdump's on each
#
# machine/ is the machine itself (package machine, no files or terminal);
# cli/ is tinyemu, the command-line front end.

ODIN    ?= odin
CROSS   ?= riscv64-elf-
BUILD   := build
EMU     := $(BUILD)/tinyemu

# The test programs: RV32IM + Zicsr ELF files, linked by tests/link.ld to start
# at RAM_BASE (0x80000000).
ARCH    := -march=rv32im_zicsr -mabi=ilp32
TESTS   := $(wildcard tests/*.s)
TEST_ELFS := $(patsubst tests/%.s,$(BUILD)/tests/%.elf,$(TESTS))

.PHONY: all check clean

all: $(EMU)

$(EMU): $(wildcard machine/*.odin cli/*.odin)
	@mkdir -p $(BUILD)
	$(ODIN) build cli -out:$@ -vet -debug

$(BUILD)/tests/%.elf: tests/%.s tests/link.ld
	@mkdir -p $(BUILD)/tests
	$(CROSS)as $(ARCH) $< -o $(BUILD)/tests/$*.o
	$(CROSS)ld -m elf32lriscv -T tests/link.ld $(BUILD)/tests/$*.o -o $@

check: $(EMU) $(TEST_ELFS)
	@sh tests/check.sh $(EMU) $(BUILD)/tests $(TESTS)
	@sh tests/compare_disasm.sh $(EMU) $(CROSS)objdump $(TEST_ELFS)

clean:
	rm -rf $(BUILD)
