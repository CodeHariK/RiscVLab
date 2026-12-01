# Builds the Odin xv6 kernel and runs it on the emulator.
#
#   make            build build/kernel (an ELF starting at 0x80000000)
#   make run        run it on rvemu with the console (Ctrl-A x quits)
#   make check      run it and check it boots (with TRACE)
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

.PHONY: all run check debug clean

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

run: $(KERNEL)
	$(EMULATOR) $(KERNEL) --console

# Boots the TRACE kernel, typing "hi" and Enter, until initcode's last
# check (or a panic); then looks for the lines it must have printed: the
# console echoes what is typed, and the trace shows initcode's system
# calls (the second uptime at least 2 ticks after the first). initcode
# checks the exit statuses itself: if one is wrong, init exits and the
# kernel panics.
CHECK_LINES := "getpid() -> 1" "sbrk(4096, 2) -> 4096" "pause(2) -> 0" \
               "fork() -> 2" "exit(7)" "wait(4080) -> 2" \
               "kill(3) -> 0" "exit(-1)" "wait(4080) -> 3" "wait(0) -> -1"
check:
	@$(MAKE) --no-print-directory TRACE=1 all
	@$(EMULATOR) build/trace/kernel --input "$$(printf 'hi\r')" --until "wait(0) -> -1" --until "panic" > build/check.log 2>&1; \
	ok=1; \
	grep -q "^xv6odin kernel is booting$$" build/check.log || ok=0; \
	grep -q "^hi$$" build/check.log || ok=0; \
	for line in $(CHECK_LINES); do \
	  grep -q "^pid [0-9]* initcode: $$line$$" build/check.log || { echo "missing: $$line"; ok=0; }; \
	done; \
	up=$$(sed -n 's/^pid 1 initcode: uptime() -> //p' build/check.log | tr '\n' ' '); \
	echo $$up | awk '{ exit !($$2 - $$1 >= 2) }' || ok=0; \
	if [ $$ok = 1 ]; then \
	  echo "PASS xv6odin: booted; typed input echoed; initcode's system calls: fork, exit, wait, kill"; \
	else echo "FAIL xv6odin:"; cat build/check.log; exit 1; fi

debug: $(KERNEL)
	$(DEBUGGER) $(KERNEL)

clean:
	rm -rf $(BUILD)
