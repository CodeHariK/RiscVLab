# Builds the Odin xv6 kernel and runs it on the emulator.
#
#   make            build build/kernel (an ELF starting at 0x80000000)
#   make run        run it on rvemu with the console (Ctrl-A x quits)
#   make check      boot into stock sh, type commands, check the output
#   make usertests  run stock xv6's usertests -q (about 7 minutes;
#                   FULL=1: every test, much longer)
#   make TRACE=1    print every system call (build/trace/kernel)
#   make debug      open it in the debugger (rvdbg)
#   make clean
#
# How the kernel is built (Odin has a freestanding RISC-V target, but two
# things need help):
#   1. odin build -build-mode:llvm: the kernel as LLVM IR, not machine
#      code. Odin always compiles RISC-V code for the "medlow" code model,
#      whose addresses must be within 2 GiB of 0; the kernel lives at
#      0x80000000. So:
#   2. llc (LLVM's compiler, the version Odin uses) turns the IR into an
#      object file with -code-model=medium ("medany": every address
#      pc-relative), for rv64gc with the double-float ABI, as xv6's C is
#      built, each function in its own section.
#   3. ld links it with entry.S, kernel.ld laying it out, and drops the
#      sections nothing uses (--gc-sections: Odin's runtime has helpers
#      with floating-point code the kernel never calls).
#   4. The emulator has no F or D, so the kernel must hold no
#      floating-point instructions: the build checks (no floats in kernel
#      code, as in xv6).
#   5. kernel.lines (which line of which .odin file each instruction came
#      from, out of the debug info) for the debugger's Source view.

ODIN    ?= odin
CROSS   ?= riscv64-elf-
# llc must be the LLVM Odin itself is built with (Homebrew: llvm@22).
LLVM_BIN ?= $(shell brew --prefix llvm@22 2>/dev/null)/bin
LLC     := $(LLVM_BIN)/llc
EMULATOR := ../emulator/build/rvemu
DEBUGGER := ../emulator/build/rvdbg
# The disk: stock xv6's file system image, with its user programs
# (../tests/xv6: fetch.sh, then build.sh). The emulator works on a copy
# in memory, so the image doesn't change.
DISK    := ../tests/xv6/src/fs.img

BUILD   := build
# make TRACE=1: the kernel prints every system call (syscall.odin), built
# in a folder of its own.
TRACE   ?= 0
ifeq ($(TRACE),1)
BUILD   := build/trace
endif
KERNEL  := $(BUILD)/kernel
SOURCES := $(wildcard kernel/*.odin)

# Light optimization by default: every procedure stays a procedure, so the
# debugger can stop in walk or kinit and steps follow the source (-o:speed
# inlines most of them away, and boots about 25% faster: make
# ODIN_OPT=-o:speed). One IR module either way, for llc.
ODIN_OPT   ?= -o:minimal
ODIN_FLAGS := -target:freestanding_riscv64 -build-mode:llvm -no-crt -no-entry-point \
              -default-to-nil-allocator -no-thread-local -debug $(ODIN_OPT) -use-single-module -vet
ifeq ($(TRACE),1)
ODIN_FLAGS += -define:TRACE=true
endif
LLC_FLAGS  := -mtriple=riscv64 -mattr=+m,+a,+c,+f,+d -target-abi=lp64d \
              -code-model=medium -O2 -function-sections -data-sections -filetype=obj

.PHONY: all run check usertests debug clean

all: $(KERNEL)

# Odin writes the IR into the folder given as -out, as ".ll".
$(BUILD)/kernel_odin.o: $(SOURCES)
	@rm -rf $(BUILD)/ir; mkdir -p $(BUILD)/ir
	$(ODIN) build kernel $(ODIN_FLAGS) -out:$(abspath $(BUILD)/ir)
	$(LLC) $(LLC_FLAGS) $(BUILD)/ir/.ll -o $@

# The kernel's assembly: entry.S, riscv.S (the CSR accessors), ...
ASM_OBJECTS := $(patsubst kernel/%.S,$(BUILD)/%.o,$(wildcard kernel/*.S))

$(BUILD)/%.o: kernel/%.S
	@mkdir -p $(BUILD)
	$(CROSS)as -march=rv64imafdc_zicsr_zifencei -mabi=lp64d -g $< -o $@

$(KERNEL): $(ASM_OBJECTS) $(BUILD)/kernel_odin.o kernel/kernel.ld
	$(CROSS)ld --gc-sections -T kernel/kernel.ld $(ASM_OBJECTS) $(BUILD)/kernel_odin.o -o $@
	@floats=$$($(CROSS)objdump -d $@ | awk -F'\t' '$$3 ~ /^(c\.)?f/ && $$3 !~ /^fence/' | wc -l); \
	if [ $$floats -ne 0 ]; then \
	  echo "error: $@ has $$floats floating-point instructions (the emulator has no F or D):"; \
	  $(CROSS)objdump -d $@ | awk -F'\t' '$$3 ~ /^(c\.)?f/ && $$3 !~ /^fence/' | head; \
	  rm -f $@; exit 1; \
	fi
	@sh ../tests/elf_lines.sh $@ $(CURDIR) > $(KERNEL).lines
	$(CROSS)objdump -d $@ > $(KERNEL).dis

$(DISK):
	@echo "error: no $(DISK): run ../tests/xv6/fetch.sh, then ../tests/xv6/build.sh"; exit 1

run: $(KERNEL) $(DISK)
	$(EMULATOR) $(KERNEL) --disk $(DISK) --console

# Boots each kernel on stock xv6's disk, typing three commands into its
# shell, and looks for the lines it must have printed:
#   - the kernel: init started sh; ls listed the disk; a pipe (echo into
#     wc) and echo ran, and sh prompted again after each ("$ " before
#     their output). The console echoes the commands as they arrive,
#     before init's first line, as typing ahead does.
#   - the TRACE kernel: the superblock (as stock mkfs made it), init
#     making the console (mknod) and sh started by exec.
# --until panic and --max-steps: a panic, or a shell that never answers,
# ends the run instead of hanging it.
CHECK_INPUT := "$$(printf 'ls\recho hello | wc\recho hello from xv6odin\r')"
CHECK_RUN   := --disk $(DISK) --input $(CHECK_INPUT) --max-steps 1000000000 --until panic
CHECK_LINES := "xv6odin kernel is booting" "init: starting sh" "README  *2 2 2441" \
               "usertests  *2 15 [0-9]*" "\$$ 1 1 6 *" "\$$ hello from xv6odin"
CHECK_TRACE := "fs: 2000 blocks, 1953 data, 200 inodes, 31 log at 2, inodes at 33, bitmap at 46" \
               "pid 1 init: mknod([0-9]*, 1, 0) -> 0" "pid 2 sh: exec([0-9]*, [0-9]*) -> 1"
check: $(KERNEL) $(DISK)
	@$(MAKE) --no-print-directory TRACE=1 all
	@$(EMULATOR) $(KERNEL) $(CHECK_RUN) --until '$$ hello from xv6odin' > build/check.log 2>&1; \
	$(EMULATOR) build/trace/kernel $(CHECK_RUN) --until "sh: open(" > build/check-trace.log 2>&1; \
	ok=1; \
	for line in $(CHECK_LINES); do \
	  grep -q "^$$line$$" build/check.log || { echo "missing: $$line"; ok=0; }; \
	done; \
	for line in $(CHECK_TRACE); do \
	  grep -q "^$$line$$" build/check-trace.log || { echo "missing: $$line"; ok=0; }; \
	done; \
	if [ $$ok = 1 ]; then \
	  echo "PASS xv6odin: stock init and sh from the disk: ls, a pipe, echo"; \
	else echo "FAIL xv6odin:"; cat build/check.log build/check-trace.log; exit 1; fi

# Stock xv6's own test suite, typed into sh: fork, exec, pipes, the file
# system, running out of memory and disk, bad pointers, deliberate faults
# (the "usertrap(): unexpected scause" lines are tests faulting on
# purpose: the kernel kills that process and the test says OK). The run
# ends at "ALL TESTS PASSED", "SOME TESTS FAILED" or a panic; the output
# goes to build/usertests.log as it runs.
USERTESTS := usertests$(if $(FULL),, -q)
usertests: $(KERNEL) $(DISK)
	@echo "running \"$(USERTESTS)\" (output in $(BUILD)/usertests.log)..."
	@$(EMULATOR) $(KERNEL) --disk $(DISK) --input "$$(printf '$(USERTESTS)\r')" \
	  --until "ALL TESTS PASSED" --until "SOME TESTS FAILED" --until panic > $(BUILD)/usertests.log 2>&1; \
	tests=$$(grep -c '^test ' $(BUILD)/usertests.log); \
	if grep -q "ALL TESTS PASSED" $(BUILD)/usertests.log; then \
	  echo "PASS xv6odin usertests: $$tests tests, ALL TESTS PASSED"; \
	else echo "FAIL xv6odin usertests ($$tests tests started); the end of the output:"; \
	  tail -20 $(BUILD)/usertests.log; exit 1; fi

debug: $(KERNEL) $(DISK)
	$(DEBUGGER) $(KERNEL) --disk $(DISK)

clean:
	rm -rf $(BUILD)
