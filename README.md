# rpi-firmware — VPU Suspend-to-RAM for Raspberry Pi Zero 2W

Custom VideoCore IV firmware that adds true suspend-to-RAM with SDRAM
self-refresh to the Raspberry Pi. Based on
[librerpi/rpi-open-firmware](https://github.com/librerpi/rpi-open-firmware).

The stock Pi firmware has no suspend support. The VPU halt loop draws 22–70 mA.
External MOSFET switching gets 0 mA but requires a full 15–25 s cold boot.

This project targets the middle ground: **~2–5 mA suspend with sub-second wake**,
by writing the VPU resume code that Broadcom never shipped.

## Status

**Phase 0 — Code complete. All objects compile clean. Awaiting first hardware boot.**

| Metric | Value |
|--------|-------|
| Source files | 5 (suspend.c, resume.S, state.h, boot_suspend_hook.c/h) |
| Total lines | ~1,920 |
| VC4 instructions | 855 |
| Register bugs found & fixed | 22 |
| Compiler flags | `-Wall -Werror` (clean) |
| External audit issues | 20 identified, all software-fixable resolved |

## Table of Contents

- [Architecture](#architecture)
- [Getting Started](#getting-started)
  - [Prerequisites](#prerequisites)
  - [Option A: Docker Build (recommended)](#option-a-docker-build-recommended)
  - [Option B: Native Build (macOS / Linux)](#option-b-native-build-macos--linux)
- [Flashing & Hardware Setup](#flashing--hardware-setup)
- [Project Roadmap](#project-roadmap)
- [Directory Structure](#directory-structure)
- [Source Files](#source-files)
- [How It Works](#how-it-works)
- [QEMU / Cross-Architecture](#qemu--cross-architecture)
- [Docs](#docs)
- [References](#references)
- [License](#license)

## Architecture

```
+-----------------------------------------------------+
|                   SD Card (FAT32)                    |
|  bootcode.bin <- our custom VPU firmware             |
|  kernel.img   <- stock Linux kernel                  |
|  config.txt   <- minimal boot config                 |
+----------------------+------------------------------+
                       | loaded by mask ROM
+----------------------v------------------------------+
|              VPU Firmware (this project)             |
|                                                      |
|  start.S                -> vector table, entry point |
|  romstage.c             -> early init + sdram_init() |
|  boot_suspend_hook.c *  -> resume check (pre-SDRAM)  |
|                           + suspend trigger (post-ARM)|
|  sdram.c                -> LPDDR2 PLL, PHY, timing   |
|  suspend.c           *  -> save state, self-refresh, |
|                           ARM power-off, VPU sleep   |
|  resume.S            *  -> wake handler, PLL relock, |
|                           state restore, ARM reboot  |
|  arm_monitor.c          -> mailbox IPC with Linux    |
|                                                      |
|  arm_chainloader/       -> ARM: eMMC, FAT, load kern |
|                                                      |
|  Boot flow:                                          |
|    ROM -> start.S -> _main()                         |
|      -> check_resume_from_suspend() *                |
|        +-- resume? -> jump to resume_entry -> restore|
|        +-- cold boot -> sdram_init -> ARM boot       |
|      -> enter_suspend_mode() * (when triggered)      |
|        -> suspend_enter() -> save -> sleep -> wake   |
+----------------------+------------------------------+
                       | boots
+----------------------v------------------------------+
|              Linux (headless, minimal)               |
|  suspend trigger: echo mem > /sys/power/state        |
|  OR: custom ioctl / mailbox message to VPU           |
+-----------------------------------------------------+
```

## Getting Started

### Prerequisites

- **Docker Desktop** (recommended) — or native toolchains (see below)
- **Git** with submodule support
- **A Raspberry Pi Zero 2W** (for flashing/testing)
- **USB-UART cable (3.3 V TTL)** — CP2102 or FTDI. **Must be 3.3 V, not 5 V!**

### Clone

```bash
git clone --recurse-submodules https://github.com/bhoot1234567890/vc4-suspend.git
cd vc4-suspend
```

If you already cloned without `--recurse-submodules`:

```bash
git submodule update --init --recursive
```

---

### Option A: Docker Build (recommended)

The Docker build is fully self-contained. It builds the vc4-elf cross-compiler
toolchain from source in stage 1 (cached after first run), then compiles all
libraries and firmware in stage 2.

**On Apple Silicon macOS:** Docker runs arm64 Linux containers natively — no
QEMU or emulation overhead.

**On x86_64:** Works identically — both compilers are cross-compilers that run
on the host and emit code for vc4/arm targets. See
[QEMU / Cross-Architecture](#qemu--cross-architecture) for details.

```bash
# Build the firmware image (~30 min first time, ~2 min after toolchain cached)
docker build -t rpi-firmware .

# Extract bootcode.bin to build/
mkdir -p build
docker run --rm -v "$(pwd)/build:/out" rpi-firmware
ls -la build/bootcode.bin
```

Or use the Makefile shortcut:

```bash
make docker-build
```

**What the Docker build does:**

1. **Stage 1 (toolchain)** — Clones [itszor/vc4-toolchain](https://github.com/itszor/vc4-toolchain),
   applies build flags (`--disable-werror --disable-bootstrap`), builds `vc4-elf-gcc`.
   This layer is cached by Docker after the first build.

2. **Stage 2 (firmware)** — Installs `gcc-arm-none-eabi` from Debian, copies the vc4
   toolchain from stage 1, then builds:
   - `libcommon.a` (vc4 + arm targets)
   - `libnotc.a`, `libtlsf.a` (arm target)
   - Our suspend objects (`suspend.o`, `resume.o`, `boot_suspend_hook.o`)
   - `arm_chainloader.bin` (ARM bare-metal bootloader)
   - `bootcode.bin` (final firmware with suspend support)

---

### Option B: Native Build (macOS / Linux)

#### 1. Build the VC4 Toolchain

```bash
./scripts/setup-toolchain.sh
# Installs to toolchain/vc4-toolchain/prefix/bin/vc4-elf-*
# Takes 30-60 min. Includes Apple Silicon patches on macOS.
```

#### 2. Install ARM Bare-Metal Toolchain

```bash
# macOS
brew install arm-none-eabi-gcc

# Debian/Ubuntu
sudo apt-get install gcc-arm-none-eabi libnewlib-arm-none-eabi

# Arch
sudo pacman -S arm-none-eabi-gcc arm-none-eabi-newlib
```

#### 3. Build

```bash
make
# Output: build/bootcode.bin
```

---

## Flashing & Hardware Setup

### Hardware Required

| Item | Why | ~Cost |
|------|-----|-------|
| **USB-UART cable (3.3 V TTL)** | Only way to see VPU firmware output. MUST be 3.3 V! | $8-12 |
| Pi Zero 2W | Target board | - |
| Micro SD card (8 GB+) | bootcode.bin + kernel | $5 |
| USB power meter (INA219) | Measure current at each suspend stage | $10-15 |
| Breadboard + jumpers | UART + GPIO3 wake button | $5 |
| Tactile push button | GPIO3 wake trigger for testing | $1 |

### UART Wiring

```
Pi Zero 2W Header        USB-UART Cable
-----------------         --------------
Pin 6  (GND)       ----- GND (black)
Pin 8  (GPIO14/TX) ----- RX  (white/yellow)
Pin 10 (GPIO15/RX) ----- TX  (green)

WARNING: DO NOT connect the 5V/VCC wire from the UART cable!
         Power the Pi from its own USB port.

Serial settings: 115200 baud, 8N1, no flow control
```

### GPIO3 Wake Button

```
Pi Zero 2W Header
-----------------
Pin 5  (GPIO3/SCL) --+
                     +-- Tactile button -- Pin 9 (GND)
                     |
         (internal pull-up; button pulls LOW->HIGH edge to wake)
```

### SD Card Layout

```
/boot/ (FAT32)
+-- bootcode.bin    <- from build/ (our firmware)
+-- kernel.img      <- stock Raspberry Pi OS kernel
+-- config.txt      <- see sd-card/config.txt
+-- cmdline.txt     <- see sd-card/cmdline.txt
```

Flash with:

```bash
make flash SD=/Volumes/boot    # macOS
make flash SD=/mnt/sdcard       # Linux
# or
./scripts/flash-sd.sh /path/to/sd
```

Connect UART and boot:

```bash
make monitor
# Insert SD into Pi and power on - firmware output on serial console
```

---

## Project Roadmap

### Phase 0 - Environment & Toolchain (done)
- [x] Build VC4 cross-compiler (8 patches for Apple Silicon)
- [x] Clone rpi-open-firmware as submodule
- [x] Docker build system
- [ ] First hardware boot via UART

### Phase 1 - Understand Boot Flow (done)
- [x] Trace start.S -> romstage.c -> sdram_init -> ARM boot
- [x] Annotate sdram.c with LPDDR2 spec references
- [x] Map PLL + clock tree registers
- [x] Document power domain registers
- [x] Identify GPIO3 -> VPU IC0 interrupt path

### Phase 2 - SDRAM Self-Refresh (code complete)
- [x] Enter SDRAM standby + clock gate + PLL power-down
- [x] Exit: PLL relock (3 retries) + DLL kick + ZQ recal
- [x] SDRAM pattern test (8 patterns x 64 words)
- [ ] Measure current at each stage

### Phase 3 - VPU State Save/Restore (code complete)
- [x] Save scalar registers r0-r31 (assembly)
- [x] Save/restore IC0, IC1, GPIO, PLL state
- [x] 12 compile-time offset assertions
- [ ] Hardware verify: registers match after restore

### Phase 4 - GPIO3 Wake (code complete)
- [x] GPIO3 rising-edge + VPU IC0 routing
- [x] VPU `sleep` instruction (halt until interrupt)
- [x] Reduce VPU clock + gate unnecessary PLLs
- [ ] Measure quiescent current

### Phase 5 - Full Suspend/Resume (code complete)
- [x] save -> self-refresh -> ARM power-off -> VPU sleep
- [x] wake -> PLL relock -> SDRAM restore -> ARM reboot
- [x] Boot integration hooks in romstage.c
- [ ] End-to-end timing measurements
- [ ] 100-cycle reliability test

### Phase 6 - Linux Integration (stretch)
- [ ] Custom mailbox message: Linux -> VPU "suspend now"
- [ ] VPU waits for ARM halt, then suspends
- [ ] On resume: warm-boot ARM with preserved SDRAM

---

## Directory Structure

```
rpi-firmware/
+-- README.md                  <- this file
+-- Makefile                   <- build orchestration (native + docker)
+-- Dockerfile                 <- multi-stage: vc4 toolchain + firmware
+-- .dockerignore
+-- .gitmodules                <- submodule: rpi-open-firmware
|
+-- src/                       <- our suspend-to-RAM implementation
|   +-- suspend.c              <- SDRAM self-refresh, ARM power-gate, VPU sleep (1240 lines)
|   +-- resume.S               <- VPU wake handler + atomic register save (306 lines)
|   +-- state.h                <- state struct + 12 compile-time assertions (216 lines)
|   +-- boot_suspend_hook.c    <- boot integration hooks (140 lines)
|   +-- boot_suspend_hook.h    <- header with integration instructions
|   +-- tests/
|       +-- test_sdram_selfrefresh.c
|       +-- test_state_save.c
|       +-- test_gpio3_wake.c
|
+-- upstream/                  <- git submodule: librerpi/rpi-open-firmware
|   +-- firmware/              <- VPU firmware (start.S, romstage.c, sdram.c, ...)
|   +-- arm_chainloader/       <- ARM bootloader (loads kernel from SD)
|   +-- common/                <- shared libs (libcommon, broadcom headers)
|   +-- notc/                  <- libnotc (minimal C runtime)
|   +-- tlsf/                  <- libtlsf (memory allocator)
|
+-- scripts/
|   +-- setup-toolchain.sh     <- build VC4 + ARM toolchains (native)
|   +-- build-firmware.sh      <- standalone build script
|   +-- flash-sd.sh            <- copy bootcode.bin to SD card
|   +-- serial-monitor.sh     <- open minicom/screen to UART
|
+-- sd-card/
|   +-- config.txt             <- Pi boot config
|   +-- cmdline.txt            <- kernel command line
|
+-- docs/
|   +-- JOURNAL.md             <- experiment log (sessions, discoveries, bugs)
|   +-- register-map.md        <- annotated BCM283x register map (22 bugs fixed)
|   +-- sdram-init-flow.md     <- SDRAM init / self-refresh sequences
|
+-- build/                     <- generated (gitignored)
+-- toolchain/                 <- generated (gitignored)
```

---

## Source Files

### Our Additions (`src/`)

| File | Lines | Purpose |
|------|-------|---------|
| `suspend.c` | 1240 | Full suspend orchestration: state save, SDRAM self-refresh entry/exit (PLL 3-retry relock, DLL 3-kick restart, ZQ recalibration, 8-pattern memory test), ARM power-gate, GPIO3 wake config, VPU `sleep`, clock gating, and all restore paths |
| `resume.S` | 306 | VPU assembly: `_save_vpu_regs` (atomic r2-r31 + SP/LR/SR/PC save), `_resume_entry` (magic validation -> PLL relock -> SDRAM exit -> ARM reboot -> register restore -> return) |
| `state.h` | 216 | `suspend_state_t` struct with magic, version, checksum, stack canary, 32 GP regs, SR/LR/PC, PLL config, GPIO state, IC state, SDRAM config. 12 `_Static_assert` offset checks for asm <-> C agreement |
| `boot_suspend_hook.c` | 140 | `check_resume_from_suspend()` - early-boot resume path (pre-SDRAM, jumps to resume.S if valid state in SDRAM). `enter_suspend_mode()` - triggers suspend after platform init |
| `boot_suspend_hook.h` | 17 | Public header + integration instructions for romstage.c |

### Upstream Integration (3-line patch to `romstage.c`)

```diff
+#include "../../src/boot_suspend_hook.h"

 void _main() {
     pl011_uart_init(115200);
+    check_resume_from_suspend();  /* if valid suspend state, never returns */
     ...
+    enter_suspend_mode();         /* suspend-to-RAM; returns after GPIO3 wake */
     monitor_start();
 }
```

---

## How It Works

### Suspend Entry

```
Linux sends suspend trigger (mailbox or custom ioctl)
  |
  v
enter_suspend_mode() [boot_suspend_hook.c]
  -> suspend_enter() [suspend.c]
      |
      +-- 1. Save VPU registers (r6-r24, r27-r31, SP, LR, SR, PC)
      |      via _save_vpu_regs [resume.S] - assembly avoids prologue clobbering
      |
      +-- 2. Save peripheral state
      |      +-- PLL config (VCO freq, MDIV, post-divider)
      |      +-- GPIO alt-functions, pull-ups, output levels
      |      +-- VPU IC0/IC1 interrupt routing
      |      +-- SDRAM config (MR2, MR3 values)
      |
      +-- 3. Power-gate ARM
      |      PM_PROC = PM_PASSWORD (clears all bits, removes power)
      |
      +-- 4. SDRAM self-refresh
      |      +-- Wait IDLE -> set STBY -> wait SDUP clear
      |      +-- Gate SDRAM clock (CM_SDCCTL)
      |      +-- Power-down DDR PLL (APHY registers)
      |
      +-- 5. Gate unnecessary clocks & lower VPU clock
      |
      +-- 6. Configure GPIO3 wake (rising-edge + VPU IC0)
      |
      +-- 7. VPU `sleep` instruction
             <- CPU halts here (~2-5 mA) <-
```

### Wake & Resume

```
GPIO3 rising edge fires IC0 interrupt -> VPU wakes from `sleep`
  |
  +-- Verify GPIO3 level (filter spurious wakes)
  |
  +-- 1. Restore VPU clock
  |
  +-- 2. SDRAM exit self-refresh
  |      +-- PHY reset
  |      +-- DDR PLL relock (3 retries with full power-cycle)
  |      +-- DLL restart with OMAP3-style kick (3 retries)
  |      +-- Un-gate SDRAM clock
  |      +-- Clear STBY, re-enable controller, wait SDUP
  |      +-- ZQ recalibration (JEDEC-mandated)
  |      |     +-- PVT compensation (DPHY + APHY)
  |      |     +-- ZQ cal command via MR10
  |      |     +-- Restore MR2 (RL/WL) + MR3 (IO config)
  |      +-- 8-pattern memory integrity test
  |
  +-- 3. Restore peripheral state (PLLs -> GPIO -> IC0/IC1)
  |
  +-- 4. Power-on ARM
  |      PM_PROC: POWUP -> POWOK -> ISPOW -> MEMREP -> MRDONE -> ISFUNC -> ARMRSTN
  |      (tries CFG 0,1,2,3 if POWOK fails)
  |
  +-- 5. Restore VPU registers + return
```

---

## QEMU / Cross-Architecture

### Verified Platforms

| Host | Method | Status | bootcode.bin |
|------|--------|--------|--------------|
| Apple Silicon (arm64) | Docker native | ✅ Works | 109 KB |
| Apple Silicon (arm64) | Docker + Rosetta 2 (x86_64) | ✅ Works | 102 KB |
| x86_64 Linux | Docker native | ✅ Works | 102 KB |

The size difference (109 vs 102 KB) is due to different toolchain versions producing slightly different object code.

### Docker on Apple Silicon (arm64 host)

No special setup. Docker Desktop on Apple Silicon runs arm64 Linux containers
natively with near-native performance:

```bash
docker build -t rpi-firmware .
```

**Nested emulation (optional):** You can also build via Rosetta 2 emulation
to test x86_64 compatibility:

```bash
# Run x86_64 Debian container via Rosetta 2, then build
docker run --platform linux/amd64 -v "$(pwd):/src" -w /src debian:bookworm-slim \
  bash -c "apt-get update && apt-get install -y build-essential git ... && make"
```

Verified: ARM64 → Rosetta 2 → x86_64 → vc4-elf-gcc → VC4 firmware works.

### Docker on x86_64 (Intel/AMD host)

Works identically - no `--platform` flag needed. Both `vc4-elf-gcc` and
`arm-none-eabi-gcc` are **cross-compilers**: they run on the host architecture
and emit code for their respective targets (VideoCore IV / ARM). The Dockerfile
installs or builds the host-native versions of these compilers.

```bash
docker build -t rpi-firmware .
```

### If You Need arm64 Emulation (rare)

If you need to run actual arm64 Docker images on x86_64 (not needed for building
this firmware, but useful for testing arm64 binaries):

```bash
# Install QEMU binfmt support (one-time)
docker run --rm --privileged multiarch/qemu-user-static --reset -p yes

# Now arm64 images work transparently
docker run --platform linux/arm64 debian:bookworm-slim uname -m
# -> aarch64
```

### Native Build on x86_64 Linux

```bash
sudo apt-get install gcc-arm-none-eabi libnewlib-arm-none-eabi
./scripts/setup-toolchain.sh    # builds vc4-elf-gcc from source
make
```

---

## Docs

- **[docs/JOURNAL.md](docs/JOURNAL.md)** - Experiment log. Every session,
  discovery, bug, and register fix documented chronologically.

- **[docs/register-map.md](docs/register-map.md)** - Annotated BCM2835/BCM2710
  register map: GPIO, VPU IC0, SDRAM controller, clock manager, SDRAM PHY
  (analog + digital), power management, ARM control block. All addresses
  verified against Broadcom auto-generated headers. 22 bugs found and fixed.

- **[docs/sdram-init-flow.md](docs/sdram-init-flow.md)** - Step-by-step
  walkthrough of the SDRAM init from upstream `sdram.c`, annotated with what
  self-refresh exit needs vs. cold boot. Full entry/exit sequences with retry logic.

---

## References

- [librerpi/rpi-open-firmware](https://github.com/librerpi/rpi-open-firmware) - upstream open-source VPU firmware
- [itszor/vc4-toolchain](https://github.com/itszor/vc4-toolchain) - VC4 GCC cross-compiler
- [hermanhermitage/videocoreiv](https://github.com/hermanhermitage/videocoreiv) - VPU ISA docs and register maps
- [BCM2835 ARM Peripherals](https://www.raspberrypi.org/documentation/hardware/raspberrypi/bcm2835/BCM2835-ARM-Peripherals.pdf) - official peripheral datasheet
- [Broadcom Patent US20110264902A1](https://patents.google.com/patent/US20110264902A1) - VPU suspend-to-SDRAM technique (expired 2017)
- [VideoCore IV 3D Architecture Guide](https://docs.broadcom.com/docs/12358545) - QPU reference

## License

Our additions (`src/`): **GPLv2+** (matching upstream rpi-open-firmware).

Broadcom headers in `upstream/common/broadcom/`: **3-Clause BSD**.
