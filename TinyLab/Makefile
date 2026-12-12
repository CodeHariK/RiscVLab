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
TESTS   := $(wildcard tests/*.s)
TEST_ELFS := $(patsubst tests/%.s,$(BUILD)/tests/%.elf,$(TESTS))

.PHONY: all check debugger debugui clean

all: $(EMU)

$(EMU): $(wildcard machine/*.odin cli/*.odin)
	@mkdir -p $(BUILD)
	$(ODIN) build cli -out:$@ -vet -debug

DBG     := $(BUILD)/tinydbg

debugger: $(DBG)

# The test programs too, for its Programs window.
debugui: $(DBG) $(TEST_ELFS)
	./$(DBG) $(PROGRAM)

$(DBG): $(wildcard machine/*.odin debugger/*.odin ../emulator/debugger/ui/*.odin)
	@mkdir -p $(BUILD)
	$(ODIN) build debugger -out:$@ -vet -debug

$(BUILD)/tests/%.elf: tests/%.s tests/link.ld tests/elf_lines.sh
	@mkdir -p $(BUILD)/tests
	$(CROSS)as $(ARCH) -g $< -o $(BUILD)/tests/$*.o
	$(CROSS)ld -m elf32lriscv -T tests/link.ld $(BUILD)/tests/$*.o -o $@
	OBJDUMP=$(CROSS)objdump sh tests/elf_lines.sh $@ $< > $(BUILD)/tests/$*.lines

check: $(EMU) $(DBG) $(TEST_ELFS)
	@sh tests/check.sh $(EMU) $(BUILD)/tests $(TESTS)
	@sh tests/compare_disasm.sh $(EMU) $(CROSS)objdump $(TEST_ELFS)

clean:
	rm -rf $(BUILD)
