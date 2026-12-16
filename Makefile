# Embedded Operating Systems and Architecture course
# Licensed under the MIT License. See LICENSE in the repository root.
#
# Contact: Stefano Di Carlo <stefano.dicarlo@polito.it>

# ARM bare-metal cross-compiler: runs on the host, emits Cortex-M code.
CC := arm-none-eabi-gcc

# The time slice of the round-robin scheduler, in ticks (one tick =
# 10 ms). Change it from the command line: `make QUANTUM=2 run`.
QUANTUM ?= 5

# All generated files go under build/; `make clean` just deletes it.
BUILD_DIR := build
# Final linked image. .axf is ARM's name for an ELF carrying debug info.
BIN := $(BUILD_DIR)/scratch-os.axf
IMAGE := $(BUILD_DIR)/fs.img
IMAGE_ADDR := 0x00200000
IMAGE_TOOL ?= tools/mkimage.py
PROGRAM_DIR ?= programs

# The folders that hold our source files, one folder per OS layer.
SRC_DIRS := boot kernel drivers lib src
# Find every .c file (C code) and every .s file (assembly) in those
# folders. `wildcard` is make's way of listing files that match a pattern,
# so a new file is built automatically, with no change to this Makefile.
SOURCES := $(foreach d,$(SRC_DIRS),$(wildcard $(d)/*.c) $(wildcard $(d)/*.s))
# Map each foo.c or foo.s to its build/foo.o object file. The object
# keeps the folder name, e.g. kernel/irq.s becomes build/kernel/irq.o.
# Two nested patsubst calls: the inner one rewrites ".s" sources, the
# outer one rewrites ".c" sources (a word that does not match is left
# alone, so each source is changed by the one that applies to it).
OBJECTS := $(patsubst %.c,$(BUILD_DIR)/%.o,$(patsubst %.s,$(BUILD_DIR)/%.o,$(SOURCES)))

# -mthumb / -mcpu: target the Cortex-M3's Thumb instruction set.
# -nostartfiles: no default C startup code - boot/startup.s is ours.
# -ffreestanding: no hosted environment - no full standard library, no
#  special meaning for main. Together with -nostdlib below, this makes
#  "no C library" true of the image.
# -std=gnu17: C17 plus GNU extensions (used by the inline-asm blocks).
CFLAGS := -mthumb -mcpu=cortex-m3 -nostartfiles -ffreestanding -std=gnu17
# -Iinclude: look for #include "..." headers in the include/ folder,
# so every file can write #include "cmsdk.h" whatever its own folder.
CFLAGS += -Iinclude
# -I.: also look in the project folder itself (the one holding this
# Makefile). Every other header is then written with its folder, e.g.
# #include "drivers/uart.h", the same from whatever file includes it.
CFLAGS += -I.
# -fno-builtin: GCC normally treats names like printf as the C library
# function it knows. There is no C library here (-nostdlib): our own
# printf in lib/printf.c is a plain function like any other.
CFLAGS += -fno-builtin
# Enable the standard and extra warning sets.
CFLAGS += -Wall -Wextra
# -O0 + full debug info: keep the generated code close to the source so
# it can be stepped through instruction by instruction in class.
CFLAGS += -O0 -g3
# Not -Werror: this code is kept across course years, and a new compiler
# warning should not stop the build.

# Pass the quantum to the C code: -DQUANTUM=5 defines QUANTUM as 5,
# as if kernel/task.h had `#define QUANTUM 5`.
CFLAGS += -DQUANTUM=$(QUANTUM)
# -MMD -MP: next to each .o, also write a .d file listing the headers it
# includes (included at the end of this file), so editing a header
# rebuilds every object that uses it. No byte of the code changes.
CFLAGS += -MMD -MP

# Use our linker script instead of the toolchain's default.
LDFLAGS := -T scripts/mps2_m3.ld
# Also write a map file: it shows which symbol landed at which address.
LDFLAGS += -Xlinker -Map=$(BUILD_DIR)/output.map
# -nostdlib: do not link a C library or its startup code.
LDFLAGS += -nostdlib
# -lgcc: still link libgcc, the small compiler helper library (for
# example 64-bit division, which the compiler may call on its own). It
# goes AFTER the objects on the link line: the linker takes from a
# library only the helpers that objects before it still need.
LDLIBS := -lgcc

# The command line that starts QEMU: the MPS2-AN385 board, no monitor
# console, no window, UART0 connected to this terminal, our image as
# the program. There is no semihosting: all output goes through the UART.
QEMU := qemu-system-arm -machine mps2-an385 -monitor null -nographic -serial stdio -kernel $(BIN)
QEMU += -device loader,file=$(IMAGE),addr=$(IMAGE_ADDR),force-raw=on

# These targets are command names, not files on disk.
.PHONY: all clean image run debug run-trace test programs

# Default goal: build the kernel and the packed program image.
all: $(BIN) $(IMAGE)

# Compile one .c file to a .o file, creating its build folder first.
$(BUILD_DIR)/%.o: %.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -c $< -o $@

# Assemble one .s file (hand-written assembly) to a .o file. We still
# call $(CC): GCC hands a ".s" file straight to the assembler, and the
# same CPU flags make the assembly match what the C files use.
$(BUILD_DIR)/%.o: %.s
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) -c $< -o $@

# Link every object file into the final image. The linker script is a
# prerequisite too, so editing it makes make link again.
$(BIN): $(OBJECTS) scripts/mps2_m3.ld
	$(CC) $(CFLAGS) $(LDFLAGS) $(OBJECTS) $(LDLIBS) -o $(BIN)

# --- Loadable programs (R1) ------------------------------------------
# Each programs/*.c (other than start.c, its entry point) becomes its
# own freestanding ELF, linked at address 0 by programs/programs.ld,
# sharing no compiled code with the kernel image above: assignment.md
# R1 requires every program to carry its own startup code, syscall
# stubs and printf, built separately. --emit-relocs keeps the
# relocation records the loader (R6) will need at load time.
PROGRAM_LD := $(PROGRAM_DIR)/programs.ld
PROGRAM_CFLAGS := -mthumb -mcpu=cortex-m3 -nostartfiles -ffreestanding -std=gnu17
PROGRAM_CFLAGS += -Iinclude -I. -fno-builtin -Wall -Wextra -O0 -g3 -MMD -MP
# --no-warn-rwx-segments: programs.ld puts code and data in one PT_LOAD
# segment, so the linker warns it is read/write/execute. The kernel MPU
# still gives code read + execute and data read + write (B2), and the
# flag changes no byte of the ELF, so main() stays where it is.
PROGRAM_LDFLAGS := -T $(PROGRAM_LD) -Wl,--emit-relocs -Wl,--no-warn-rwx-segments -nostdlib

# Runtime files every program links in, compiled once and reused. The
# link order is start.o, format.o, the program, printf.o, syscalls.o, so
# main() of wx_write_code lands 0x280 bytes into the slot (12 bytes of
# start.o + 628 of format.o), the address shown in the README demo. The
# official test accepts any even address in slot 0 (announcement of
# 2026-11-11), so the order is not required by the tests.
PROGRAM_PRE_OBJS := $(BUILD_DIR)/programs/runtime/start.o \
                    $(BUILD_DIR)/programs/runtime/format.o
PROGRAM_POST_OBJS := $(BUILD_DIR)/programs/runtime/printf.o \
                     $(BUILD_DIR)/programs/runtime/syscalls.o
PROGRAM_RUNTIME_OBJS := $(PROGRAM_PRE_OBJS) $(PROGRAM_POST_OBJS)

$(BUILD_DIR)/programs/runtime/start.o: $(PROGRAM_DIR)/start.c
	@mkdir -p $(dir $@)
	$(CC) $(PROGRAM_CFLAGS) -c $< -o $@

$(BUILD_DIR)/programs/runtime/syscalls.o: lib/syscalls.s
	@mkdir -p $(dir $@)
	$(CC) $(PROGRAM_CFLAGS) -c $< -o $@

$(BUILD_DIR)/programs/runtime/printf.o: lib/printf.c
	@mkdir -p $(dir $@)
	$(CC) $(PROGRAM_CFLAGS) -c $< -o $@

$(BUILD_DIR)/programs/runtime/format.o: lib/format.c
	@mkdir -p $(dir $@)
	$(CC) $(PROGRAM_CFLAGS) -c $< -o $@

# Every programs/<name>.c (the program's own main()) compiles into its
# own object, in its own tree so it never collides with the kernel's
# build/lib/*.o built from the same sources with different flags.
PROGRAM_SOURCES := $(filter-out $(PROGRAM_DIR)/start.c,$(wildcard $(PROGRAM_DIR)/*.c))
PROGRAM_ELFS := $(patsubst $(PROGRAM_DIR)/%.c,$(BUILD_DIR)/programs/%.elf,$(PROGRAM_SOURCES))

.PRECIOUS: $(BUILD_DIR)/programs/obj/%.o
$(BUILD_DIR)/programs/obj/%.o: $(PROGRAM_DIR)/%.c
	@mkdir -p $(dir $@)
	$(CC) $(PROGRAM_CFLAGS) -c $< -o $@

$(BUILD_DIR)/programs/%.elf: $(BUILD_DIR)/programs/obj/%.o $(PROGRAM_RUNTIME_OBJS) $(PROGRAM_LD)
	$(CC) $(PROGRAM_CFLAGS) $(PROGRAM_LDFLAGS) $(PROGRAM_PRE_OBJS) $< $(PROGRAM_POST_OBJS) $(LDLIBS) -o $@

# Build every loadable program's ELF (R1), packed into a real IMG1 by
# `image` below (R2).
programs: $(PROGRAM_ELFS)

# Pack every built program into a real IMG1 image (R2), using the exact
# host-tool contract from assignment.md 6.3 (big version): one `image`
# command, explicit NAME=PROGRAM.elf arguments, ELFs copied unchanged.
# NAME is each ELF's own basename, e.g. build/programs/print_plain.elf
# becomes print_plain=build/programs/print_plain.elf. The target is
# written as build/fs.img, not $(IMAGE): `make run IMAGE=build/test/fs.img`
# (the demo) must use the test-kit image as it is, never repack it.
$(BUILD_DIR)/fs.img: $(PROGRAM_ELFS) $(IMAGE_TOOL)
	@mkdir -p $(dir $@)
	python3 $(IMAGE_TOOL) image $@ $(foreach e,$(PROGRAM_ELFS),$(basename $(notdir $(e)))=$(e))

image: $(BIN) $(IMAGE)

# Build, load the image at its fixed FLASH address, then run in QEMU.
run: $(BIN) $(IMAGE)
	$(QEMU)

# Same as `run`, but paused for a debugger:
#   -S             - freeze the emulated CPU at reset
#   -gdb tcp::1234 - open a GDB server on TCP port 1234 and wait there
# From a second terminal, connect with:
#   arm-none-eabi-gdb build/scratch-os.axf   (on Linux: gdb-multiarch)
# (for a demo build, e.g. DEMO=rogue: build/demo-rogue/scratch-os.axf;
#  for QUANTUM=2: build/quantum-2/scratch-os.axf)
# and inside gdb:
#   target remote :1234
debug: $(BIN) $(IMAGE)
	$(QEMU) -S -gdb tcp::1234

# Same as `run`, plus `-d unimp`: QEMU prints a message whenever the
# program touches a register or device that QEMU does not implement.
run-trace: $(BIN) $(IMAGE)
	$(QEMU) -d unimp

# Run the official big-version test suite (test-kit/README.md): build the
# fixture image from our programs plus the kit's broken files, then run
# every test against the kernel. print_plain must be the first program.
TEST_KIT_DIR ?= test-kit
TEST_IMAGE := $(BUILD_DIR)/test-kit/big/fs.img

test: $(BIN) $(PROGRAM_ELFS)
	@if [ ! -f "$(TEST_KIT_DIR)/run_tests.py" ]; then \
		printf '%s\n' 'make test: place the published test-kit/ directory here to run the suite.'; \
		exit 2; \
	fi
	python3 $(TEST_KIT_DIR)/big/generate_fixtures.py \
		--output-dir $(BUILD_DIR)/test-kit/big/files \
		--image $(TEST_IMAGE) \
		print_plain=$(BUILD_DIR)/programs/print_plain.elf \
		$(foreach e,$(filter-out $(BUILD_DIR)/programs/print_plain.elf,$(PROGRAM_ELFS)),$(basename $(notdir $(e)))=$(e))
	python3 $(TEST_KIT_DIR)/run_tests.py --suite big --kernel $(BIN) --image $(TEST_IMAGE)

# Remove every generated file, demo and quantum builds included.
clean:
	rm -rf build

# Header dependencies written by -MMD (see CFLAGS). A missing .d file
# (before the first build) is simply skipped.
-include $(OBJECTS:.o=.d) $(PROGRAM_RUNTIME_OBJS:.o=.d) \
         $(patsubst $(PROGRAM_DIR)/%.c,$(BUILD_DIR)/programs/obj/%.d,$(PROGRAM_SOURCES))
