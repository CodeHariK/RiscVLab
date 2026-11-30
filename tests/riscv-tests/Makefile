# Builds the official riscv-tests for the emulator.
#
#   ./fetch.sh        once: download the tests into src/
#   make              build every test into build/
#
# rv64ui = 64-bit user-level integer instructions, rv64um = multiply and
# divide (the M extension), rv64ua = atomics (the A extension), rv64uc =
# compressed instructions (the C extension, assembled with C), rv64mi /
# rv64si = machine / supervisor mode. Two environments:
#
#   -p   "physical": no virtual memory, the test runs in machine mode.
#   -v   "virtual": the same rv64ui / rv64um / rv64ua / rv64uc tests run in user
#        mode under a small kernel (env/v/vm.c) that turns on Sv39 and
#        maps each page only when the test first touches it (a page
#        fault). When the test ends, it checks A is set on every page
#        used and D on every page written.
#
# Each test is an ELF that reports through `tohost`: exit code 0 = pass,
# n = test n failed.
#
# The -p tests are assembly with C preprocessor macros (.S). They need no
# C compiler: this uses the host's C preprocessor (clang on macOS) and the
# RISC-V binutils. GCC would define __riscv and __riscv_xlen itself; here
# they are given (encoding.h keeps the page constants, RISCV_PGSHIFT and
# friends, behind __riscv). The -v kernel is C, so those need RISC-V GCC
# (brew install riscv64-elf-gcc); without it, only the -p tests build.
# (PREPROCESS, not CPP: make predefines CPP, so `CPP ?=` would be ignored.)

SRC     := src
BUILD   := build
CROSS   ?= riscv64-elf-
PREPROCESS ?= clang -E -P -x assembler-with-cpp
DEFINES := -D__riscv -D__riscv_xlen=64
INCLUDE := -I$(SRC)/env/p -I$(SRC)/env -I$(SRC)/isa/macros/scalar
ARCH    := -march=rv64ima_zicsr_zifencei -mabi=lp64
LINK    := $(SRC)/env/p/link.ld

# The suites' own lists of tests (rv64ui_sc_tests, rv64um_sc_tests).
# rv64mi / rv64si: machine and supervisor mode (CSRs, traps, delegation).
# Two rv64si tests use paging (Sv39): dirty (which also uses
# mstatus.MPRV) and icache-alias.
-include $(SRC)/isa/rv64ui/Makefrag
-include $(SRC)/isa/rv64um/Makefrag
-include $(SRC)/isa/rv64ua/Makefrag
-include $(SRC)/isa/rv64uc/Makefrag
-include $(SRC)/isa/rv64mi/Makefrag
-include $(SRC)/isa/rv64si/Makefrag
TESTS := $(addprefix $(BUILD)/rv64ui-p-,$(rv64ui_sc_tests)) \
         $(addprefix $(BUILD)/rv64um-p-,$(rv64um_sc_tests)) \
         $(addprefix $(BUILD)/rv64ua-p-,$(rv64ua_sc_tests)) \
         $(addprefix $(BUILD)/rv64uc-p-,$(rv64uc_sc_tests)) \
         $(addprefix $(BUILD)/rv64mi-p-,$(rv64mi_sc_tests)) \
         $(addprefix $(BUILD)/rv64si-p-,$(rv64si_sc_tests))
LINES := $(addsuffix .lines,$(TESTS))

# The -v tests, if RISC-V GCC is here. Flags as upstream's isa/Makefile,
# but for this hart: no F, D or C (rv64g would assume them).
GCC     := $(CROSS)gcc
V_TESTS := $(if $(shell command -v $(GCC)),$(addprefix $(BUILD)/,$(rv64ui_v_tests) $(rv64um_v_tests) $(rv64ua_v_tests) $(rv64uc_v_tests)))
# -ffreestanding and libc/: Homebrew's GCC has no C library; the kernel
# needs only a few declarations (libc/string.h) and defines the functions
# itself (env/v/string.c).
# F in -march: vm.c holds one FP instruction (fssr) as data, to
# recognise an FP test on a hart without FP. It never runs, but the
# assembler must accept it. The kernel is integer code and the ABI is
# lp64 (no FP registers), so nothing else uses F (the disassembly has no
# FP instruction; fssr itself is a write to the fcsr CSR). The upstream
# link.ld puts everything in one segment, hence --no-warn-rwx-segments.
V_ARCH  := -march=rv64imaf_zicsr_zifencei -mabi=lp64
V_FLAGS := -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles -std=gnu99 -O2 -ffreestanding -Ilibc \
           -Wl,--no-warn-rwx-segments

.PHONY: all clean check-source

all: check-source $(TESTS) $(LINES) $(V_TESTS)

check-source:
	@test -d $(SRC)/env/p || { echo "riscv-tests source missing: run ./fetch.sh first"; exit 1; }

# One test: preprocess, assemble, link, and keep a disassembly to read
# alongside the emulator's trace. The test macros expand to many
# instructions joined by ';' on one line; split_statements.awk puts each on
# its own line, so the debugger's Source view can follow them one by one.
$(BUILD)/rv64ui-p-%: $(SRC)/isa/rv64ui/%.S
	$(call build_test,rv64ui-$*)

$(BUILD)/rv64um-p-%: $(SRC)/isa/rv64um/%.S
	$(call build_test,rv64um-$*)

$(BUILD)/rv64ua-p-%: $(SRC)/isa/rv64ua/%.S
	$(call build_test,rv64ua-$*)

# rv64uc is about compressed instructions, so its tests are assembled with
# C (the others stay without it, as the lessons are).
$(BUILD)/rv64uc-p-%: ARCH := -march=rv64imac_zicsr_zifencei -mabi=lp64
$(BUILD)/rv64uc-p-%: $(SRC)/isa/rv64uc/%.S
	$(call build_test,rv64uc-$*)

$(BUILD)/rv64mi-p-%: $(SRC)/isa/rv64mi/%.S
	$(call build_test,rv64mi-$*)

$(BUILD)/rv64si-p-%: $(SRC)/isa/rv64si/%.S
	$(call build_test,rv64si-$*)

$(BUILD)/rv64ui-v-%: $(SRC)/isa/rv64ui/%.S
	$(call build_v_test)

$(BUILD)/rv64um-v-%: $(SRC)/isa/rv64um/%.S
	$(call build_v_test)

$(BUILD)/rv64ua-v-%: $(SRC)/isa/rv64ua/%.S
	$(call build_v_test)

$(BUILD)/rv64uc-v-%: V_ARCH := -march=rv64imafc_zicsr_zifencei -mabi=lp64
$(BUILD)/rv64uc-v-%: $(SRC)/isa/rv64uc/%.S
	$(call build_v_test)

# A -v test: the kernel (env/v: entry.S, vm.c, string.c) and the test in
# one ELF. ENTROPY seeds the kernel's choice of physical pages, different
# for each test, as upstream (which uses md5sum; cksum is everywhere).
# No .lines map: most of the program is the kernel's C.
define build_v_test
	@mkdir -p $(BUILD)
	$(GCC) $(V_ARCH) $(V_FLAGS) -DENTROPY=0x$(shell printf %s $(@F) | cksum | cut -c 1-7) \
	  -I$(SRC)/env/v -I$(SRC)/isa/macros/scalar -T$(SRC)/env/v/link.ld \
	  $(SRC)/env/v/entry.S $(SRC)/env/v/*.c $< -o $@
	$(CROSS)objdump -d -M no-aliases $@ > $@.dis
endef

# $(1): a name for the intermediate files, e.g. rv64ui-add.
define build_test
	@mkdir -p $(BUILD)
	$(PREPROCESS) $(DEFINES) $(INCLUDE) $< | awk -f split_statements.awk > $(BUILD)/$(1).s
	$(CROSS)as $(ARCH) -g $(BUILD)/$(1).s -o $(BUILD)/$(1).o
	$(CROSS)ld -T $(LINK) $(BUILD)/$(1).o -o $@
	$(CROSS)objdump -d -M no-aliases $@ > $@.dis
endef

# Address -> source line map for the debugger's Source view (see
# tests/programs/Makefile). The source is the preprocessed test, with the
# macros expanded.
$(BUILD)/rv64ui-p-%.lines: $(BUILD)/rv64ui-p-%
	$(call line_map,rv64ui-$*)

$(BUILD)/rv64um-p-%.lines: $(BUILD)/rv64um-p-%
	$(call line_map,rv64um-$*)

$(BUILD)/rv64ua-p-%.lines: $(BUILD)/rv64ua-p-%
	$(call line_map,rv64ua-$*)

$(BUILD)/rv64uc-p-%.lines: $(BUILD)/rv64uc-p-%
	$(call line_map,rv64uc-$*)

$(BUILD)/rv64mi-p-%.lines: $(BUILD)/rv64mi-p-%
	$(call line_map,rv64mi-$*)

$(BUILD)/rv64si-p-%.lines: $(BUILD)/rv64si-p-%
	$(call line_map,rv64si-$*)

define line_map
	@echo "source $(abspath $(BUILD)/$(1).s)" > $@
	@$(CROSS)objdump --dwarf=decodedline $< | \
	  awk '$$2 ~ /^[0-9]+$$/ && $$3 ~ /^0x/ { sub(/^0x/, "", $$3); print $$3, $$2 }' >> $@
endef

clean:
	rm -rf $(BUILD)
