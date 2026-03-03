# =============================================================================
# rpi-firmware — DIY Suspend-to-RAM for Pi Zero 2W
# =============================================================================
# Wraps upstream rpi-open-firmware build system and adds our suspend module.
#
# Usage:
#   make setup      — clone upstream + build VC4 toolchain (first time)
#   make            — build bootcode.bin with suspend patches
#   make flash SD=  — flash to SD card
#   make monitor    — open UART serial console
#   make clean      — clean build artifacts
# =============================================================================

SHELL := /bin/bash

# Paths
ROOT           := $(shell pwd)
UPSTREAM       := $(ROOT)/upstream
TOOLCHAIN_DIR  := $(ROOT)/toolchain
VC4_PREFIX     := $(TOOLCHAIN_DIR)/vc4-toolchain/prefix
ARM_PREFIX     := $(TOOLCHAIN_DIR)/arm-toolchain

# Cross-compilers (populated after toolchain build)
VC4_CC         := $(VC4_PREFIX)/bin/vc4-elf-gcc
VC4_LD         := $(VC4_PREFIX)/bin/vc4-elf-ld
VC4_OBJCOPY    := $(VC4_PREFIX)/bin/vc4-elf-objcopy
VC4_OBJDUMP    := $(VC4_PREFIX)/bin/vc4-elf-objdump
ARM_CC         := arm-none-eabi-gcc
ARM_CXX        := arm-none-eabi-g++
ARM_OBJCOPY    := arm-none-eabi-objcopy

# Build output
BUILD_DIR      := $(ROOT)/build
BOOTCODE       := $(BUILD_DIR)/bootcode.bin

# Our suspend experiment sources
SUSPEND_SRC    := $(ROOT)/src
SUSPEND_OBJS   := $(BUILD_DIR)/suspend.o $(BUILD_DIR)/resume.o \
                  $(BUILD_DIR)/boot_suspend_hook.o

# VC4 compiler flags (match upstream)
VC4_CFLAGS     := -nostdlib -D__VIDEOCORE4__ -I$(UPSTREAM)/vc4_include \
                  -I$(UPSTREAM)/firmware -I$(SUSPEND_SRC) \
                  -std=c11 -Wall -Werror -O2 -fno-builtin
VC4_ASFLAGS    := -D__VIDEOCORE4__ -I$(UPSTREAM)/vc4_include
VC4_LDFLAGS    := -nostdlib -nostartfiles -T $(UPSTREAM)/firmware/linker.ld \
                  --entry=_start

# =============================================================================
# Default target
# =============================================================================
.PHONY: all
all: check-toolchain $(SUSPEND_OBJS) upstream-build
	@echo ""
	@echo "=== Build complete ==="
	@echo "Output: $(BOOTCODE)"
	@echo "Flash:  make flash SD=/Volumes/boot"

# =============================================================================
# Setup (first-time)
# =============================================================================
.PHONY: setup
setup:
	@echo "=== Setting up rpi-firmware development environment ==="
	./scripts/setup-toolchain.sh
	@echo ""
	@echo "=== Cloning upstream rpi-open-firmware ==="
	@if [ ! -d "$(UPSTREAM)/.git" ]; then \
		git clone https://github.com/librerpi/rpi-open-firmware.git $(UPSTREAM); \
	else \
		echo "Upstream already cloned."; \
	fi
	@echo ""
	@echo "=== Setup complete! Run 'make' to build. ==="

# =============================================================================
# Check toolchain exists
# =============================================================================
.PHONY: check-toolchain
check-toolchain:
	@if [ ! -x "$(VC4_CC)" ]; then \
		echo "ERROR: VC4 toolchain not found at $(VC4_CC)"; \
		echo "Run 'make setup' first."; \
		exit 1; \
	fi

# =============================================================================
# Build upstream (bootcode.bin with our suspend objects linked in)
# =============================================================================
.PHONY: upstream-build
upstream-build: $(SUSPEND_OBJS)
	@mkdir -p $(BUILD_DIR)
	@echo "=== Building arm_chainloader ==="
	cd $(UPSTREAM)/arm_chainloader && \
		PATH="$(VC4_PREFIX)/bin:$(PATH)" \
		CC=$(ARM_CC) CXX=$(ARM_CXX) OBJCOPY=$(ARM_OBJCOPY) make
	@echo "=== Building firmware + suspend (bootcode.bin) ==="
	cd $(UPSTREAM)/firmware && \
		PATH="$(VC4_PREFIX)/bin:$(PATH)" make
	cp $(UPSTREAM)/firmware/build/bootcode.bin $(BOOTCODE)

# =============================================================================
# Build our suspend experiment objects (Phase 2+)
# =============================================================================
$(BUILD_DIR)/suspend.o: $(SUSPEND_SRC)/suspend.c $(SUSPEND_SRC)/state.h
	@mkdir -p $(BUILD_DIR)
	$(VC4_CC) $(VC4_CFLAGS) -c $< -o $@

$(BUILD_DIR)/resume.o: $(SUSPEND_SRC)/resume.S
	@mkdir -p $(BUILD_DIR)
	$(VC4_CC) $(VC4_ASFLAGS) -c $< -o $@

$(BUILD_DIR)/boot_suspend_hook.o: $(SUSPEND_SRC)/boot_suspend_hook.c $(SUSPEND_SRC)/boot_suspend_hook.h $(SUSPEND_SRC)/state.h
	@mkdir -p $(BUILD_DIR)
	$(VC4_CC) $(VC4_CFLAGS) -c $< -o $@

.PHONY: suspend-objs
suspend-objs: check-toolchain $(SUSPEND_OBJS)
	@echo "=== Suspend objects built ==="
	@echo "  $(BUILD_DIR)/suspend.o"
	@echo "  $(BUILD_DIR)/resume.o"
	@echo "  $(BUILD_DIR)/boot_suspend_hook.o"

# =============================================================================
# Flash to SD card
# =============================================================================
.PHONY: flash
flash:
ifndef SD
	$(error SD not set. Usage: make flash SD=/Volumes/boot)
endif
	./scripts/flash-sd.sh $(SD)

# =============================================================================
# Serial monitor
# =============================================================================
.PHONY: monitor
monitor:
	./scripts/serial-monitor.sh

# =============================================================================
# Test targets (Phase 2+)
# =============================================================================
.PHONY: test-sdram
test-sdram: check-toolchain
	$(VC4_CC) $(VC4_CFLAGS) -DTEST_SDRAM_SELFREFRESH \
		$(SUSPEND_SRC)/tests/test_sdram_selfrefresh.c \
		$(SUSPEND_SRC)/suspend.c \
		-o $(BUILD_DIR)/test_sdram_selfrefresh

.PHONY: test-state
test-state: check-toolchain
	$(VC4_CC) $(VC4_CFLAGS) -DTEST_STATE_SAVE \
		$(SUSPEND_SRC)/tests/test_state_save.c \
		$(SUSPEND_SRC)/suspend.c \
		-o $(BUILD_DIR)/test_state_save

.PHONY: test-gpio3
test-gpio3: check-toolchain
	$(VC4_CC) $(VC4_CFLAGS) -DTEST_GPIO3_WAKE \
		$(SUSPEND_SRC)/tests/test_gpio3_wake.c \
		$(SUSPEND_SRC)/suspend.c \
		-o $(BUILD_DIR)/test_gpio3_wake

# =============================================================================
# Clean
# =============================================================================
.PHONY: clean
clean:
	rm -rf $(BUILD_DIR)
	@if [ -d "$(UPSTREAM)/build" ]; then \
		rm -rf $(UPSTREAM)/build; \
	fi
	@echo "Cleaned."

# =============================================================================
# Docker build (recommended — no macOS toolchain issues)
# =============================================================================
.PHONY: docker-build
docker-build:
	@echo "=== Building bootcode.bin via Docker ==="
	@echo "First build takes ~30-60min (vc4 toolchain). Subsequent builds are cached."
	@mkdir -p $(BUILD_DIR)
	docker build -t rpi-firmware . 2>&1 | tee /tmp/rpi-docker-build.log || \
		(echo "FAILED — see /tmp/rpi-docker-build.log"; exit 1)
	docker run --rm -v "$(BUILD_DIR):/out" rpi-firmware
	@echo ""
	@echo "=== Docker build complete ==="
	@echo "Output: $(BUILD_DIR)/bootcode.bin"

.PHONY: help
help:
	@echo "rpi-firmware — DIY Suspend-to-RAM for Pi Zero 2W"
	@echo ""
	@echo "Targets:"
	@echo "  make docker-build   Build bootcode.bin via Docker (recommended)"
	@echo "  make setup          First-time: clone upstream + build VC4 toolchain (native)"
	@echo "  make                Build bootcode.bin (native, requires toolchains)"
	@echo "  make suspend-objs   Build our suspend module objects"
	@echo "  make flash SD=path  Flash bootcode.bin + config to SD card"
	@echo "  make monitor        Open UART serial console (115200 8N1)"
	@echo "  make test-sdram     Build SDRAM self-refresh test"
	@echo "  make test-state     Build VPU state save/restore test"
	@echo "  make test-gpio3     Build GPIO3 wake interrupt test"
	@echo "  make clean          Remove build artifacts"
	@echo "  make help           Show this help"
