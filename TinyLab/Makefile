# TinyLab: the machine (an emulator in Odin) and its test programs.
#
#   make         build the emulator -> build/tinyemu
#   make check   build the test programs (tests/*.s) and check each one's
#                output against its "# expect:" lines

ODIN    ?= odin
CROSS   ?= riscv64-elf-
BUILD   := build
EMU     := $(BUILD)/tinyemu

# The test programs: RV32IM, linked to start at RAM_BASE (0x80000000),
# as raw images (objcopy -O binary).
ARCH    := -march=rv32im -mabi=ilp32
TESTS   := $(wildcard tests/*.s)
TEST_BINS := $(patsubst tests/%.s,$(BUILD)/tests/%.bin,$(TESTS))

.PHONY: all check clean

all: $(EMU)

$(EMU): $(wildcard machine/*.odin)
	@mkdir -p $(BUILD)
	$(ODIN) build machine -out:$@ -vet -debug

$(BUILD)/tests/%.bin: tests/%.s
	@mkdir -p $(BUILD)/tests
	$(CROSS)as $(ARCH) $< -o $(BUILD)/tests/$*.o
	$(CROSS)ld -m elf32lriscv -Ttext=0x80000000 $(BUILD)/tests/$*.o -o $(BUILD)/tests/$*.elf
	$(CROSS)objcopy -O binary $(BUILD)/tests/$*.elf $@

check: $(EMU) $(TEST_BINS)
	@sh tests/check.sh $(EMU) $(BUILD)/tests $(TESTS)

clean:
	rm -rf $(BUILD)
