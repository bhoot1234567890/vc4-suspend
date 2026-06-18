# vc4-suspend

> DIY suspend-to-RAM firmware for the Raspberry Pi Zero 2W, written in custom VideoCore IV (VC4) VPU code.

[![Platform](https://img.shields.io/static/v1?label=Platform&message=Raspberry%20Pi%20Zero%202W&color=c51a4a)](#)
[![Target](https://img.shields.io/static/v1?label=Target&message=VideoCore%20IV%20VPU&color=blue)](#)
[![Status](https://img.shields.io/static/v1?label=Status&message=code-complete%20%2F%20unverified%20on%20HW&color=orange)](#-status)
[![Languages](https://img.shields.io/github/languages/top/bhoot1234567890/vc4-suspend)](https://github.com/bhoot1234567890/vc4-suspend)
[![Last commit](https://img.shields.io/github/last-commit/bhoot1234567890/vc4-suspend)](https://github.com/bhoot1234567890/vc4-suspend)

The stock Raspberry Pi firmware has no suspend support. The GPU's VPU halt loop still draws **22–70 mA**, and the only way to reach ~0 mA today is external MOSFET power-cutoff — which forces a **15–25 s cold boot** on wake.

`vc4-suspend` targets the middle ground that Broadcom never shipped: **~2–5 mA suspend-to-RAM with sub-second wake.** It does so by extending the open-source [`librerpi/rpi-open-firmware`](https://github.com/librerpi/rpi-open-firmware) bootcode with hand-written VPU code that puts SDRAM into self-refresh, power-gates the ARM cores, halts the VPU on a `sleep` instruction, and reverses the whole sequence on a GPIO3 wake — restoring registers and resuming without a reboot.

> [!WARNING]
> This is a low-level hardware experiment. **No hardware boot has been performed yet** — all power/timing figures above are design targets, not measurements. All code compiles clean under `-Wall -Werror`; nothing has been validated on a live Pi.

---

## ✨ Features

- **True suspend-to-RAM on the VPU** — SDRAM enters JEDEC self-refresh, the DDR PLL powers down, and the VPU halts on its `sleep` instruction until a GPIO3 interrupt fires.
- **Sub-second, reboot-free wake** — a hand-written assembly resume path relocks the PLL, re-calibrates the PHY (DLL restart + ZQ recal), restores all saved state, and warm-boots the ARM core in place.
- **Atomic register save/restore** — `_save_vpu_regs` (VC4 assembly) captures r2–r31 plus SR/PC/SP/LR without a C prologue clobbering them; 12 `_Static_assert` offset checks lock the C struct to the assembly constants.
- **Self-checking SDRAM bring-up** — self-refresh exit runs an 8-pattern × 64-word integrity test before handing control back, so a flaky restore fails loudly instead of silently corrupting RAM.
- **Builds reproducibly anywhere Docker runs** — multi-stage Dockerfile builds the `vc4-elf-gcc` toolchain from source, then the firmware. No host compiler setup required.
- **Documented to the register bit** — `docs/register-map.md` cross-checks every address against Broadcom's auto-generated headers and records ~22 register corrections found along the way.

---

## 📦 Installation

### Prerequisites

- **Docker** (recommended path), **or** a native Linux/macOS host
- **Git** with submodule support
- To *test on hardware*: a **Raspberry Pi Zero 2W**, a micro-SD card, and a **3.3 V TTL USB-UART cable** (CP2102/FTDI — **must be 3.3 V, not 5 V**)

### Clone

```bash
git clone --recurse-submodules https://github.com/bhoot1234567890/vc4-suspend.git
cd vc4-suspend
```

If you cloned without submodules:

```bash
git submodule update --init --recursive
```

### Option A — Docker build (recommended)

Fully self-contained. Stage 1 builds `vc4-elf-gcc` from source (cached after the first run); stage 2 compiles the libraries, the ARM chainloader, and finally `bootcode.bin`.

```bash
# ~30–60 min the first time (toolchain build), ~2 min after it's cached
make docker-build
```

Output lands at `build/bootcode.bin` (~102 KB on x86_64 / ~109 KB on arm64).

<details><summary>Equivalent raw <code>docker</code> commands</summary>

```bash
docker build -t rpi-firmware .
mkdir -p build
docker run --rm -v "$(pwd)/build:/out" rpi-firmware
```

</details>

### Option B — Native build (macOS / Linux)

1. Install the ARM bare-metal toolchain:

```bash
# macOS (Homebrew)
brew install arm-none-eabi-gcc

# Debian / Ubuntu
sudo apt-get install gcc-arm-none-eabi libnewlib-arm-none-eabi
```

2. Build the VC4 toolchain and clone upstream (one-time):

```bash
make setup
```

3. Build the firmware:

```bash
make
# -> build/bootcode.bin
```

---

## 🚀 Usage

The firmware replaces the stock `bootcode.bin` on a FAT32 boot partition.

### 1. Flash to the SD card

```bash
make flash SD=/Volumes/boot      # macOS
make flash SD=/mnt/sdcard        # Linux
```

This copies `build/bootcode.bin`, `sd-card/config.txt`, and `sd-card/cmdline.txt` onto the card.

### 2. Wire the UART console

```
Pi Zero 2W                 USB-UART cable
Pin 6  (GND)       ─────── GND
Pin 8  (GPIO14 TX) ─────── RX
Pin 10 (GPIO15 RX) ─────── TX
```

> [!WARNING]
> Do **not** connect the UART cable's VCC/5V wire. Power the Pi from its own USB port only.

### 3. Wire a GPIO3 wake button

```
Pin 5 (GPIO3) ──[ tactile button ]── Pin 9 (GND)
```

An internal pull-up is configured in firmware; pressing the button produces the rising edge that wakes the VPU.

### 4. Open the console and boot

```bash
make monitor      # 115200 baud, 8N1, no flow control
```

Insert the SD card and power on the Pi. Firmware log output appears on the serial console. Because **no hardware boot has been run yet**, the suspend/resume path is exercised only by the in-tree unit tests (`src/tests/`) until first silicon bring-up.

### Build / flash targets

| Command | What it does |
|---|---|
| `make docker-build` | Build `bootcode.bin` in Docker (recommended) |
| `make setup` | First-time native setup: clone upstream + build VC4 toolchain |
| `make` | Build `bootcode.bin` natively (requires toolchains) |
| `make suspend-objs` | Compile just the suspend module objects |
| `make flash SD=<path>` | Copy `bootcode.bin` + config to a mounted SD card |
| `make monitor` | Attach to the Pi UART console |
| `make test-sdram` · `test-state` · `test-gpio3` | Build the in-tree VC4 unit tests |
| `make clean` | Remove build artifacts |

---

## ⚙️ Configuration

Runtime behaviour is driven by two files copied onto the SD card:

| File | Purpose |
|---|---|
| [`sd-card/config.txt`](sd-card/config.txt) | Minimal Pi boot config — disables Bluetooth/Wi-Fi, sets `gpu_mem=16`, enables UART. Replaces the stock `start.elf` flow. |
| [`sd-card/cmdline.txt`](sd-card/cmdline.txt) | Kernel command line. Only relevant once Linux integration (Phase 6) lands; unused for bare-metal testing today. |

The VC4 toolchain and upstream sources live in `toolchain/` and `upstream/` respectively (both gitignored / gitmodules).

---

## 🧱 How it works

`vc4-suspend` plugs two hooks into rpi-open-firmware's `_main()` boot path: an early `check_resume_from_suspend()` (run *before* `sdram_init()`) and a late `enter_suspend_mode()` (run *after* platform init). Together they implement the full suspend → wake cycle below.

```mermaid
flowchart TD
    A[Linux / test trigger] --> B["enter_suspend_mode<br/>boot_suspend_hook.c"]
    B --> C["suspend_enter<br/>suspend.c"]
    C --> D["1. Save VPU regs<br/>_save_vpu_regs (resume.S)"]
    D --> E["2. Save peripherals<br/>PLL · GPIO · IC0/IC1 · SDRAM cfg"]
    E --> F["3. Power-gate ARM<br/>PM_PROC = PM_PASSWORD"]
    F --> G["4. SDRAM self-refresh<br/>STBY → clock gate → PLL down"]
    G --> H["5. Gate clocks · lower VPU clock"]
    H --> I["6. Arm GPIO3 wake<br/>rising-edge → VPU IC0"]
    I --> J["7. VPU 'sleep'<br/>halt until interrupt (~2–5 mA target)"]

    J -. GPIO3 rising edge .-> K[IC0 interrupt wakes VPU]
    K --> L["sdram_exit_selfrefresh<br/>PLL relock · DLL kick · ZQ recal<br/>8-pattern integrity test"]
    L --> M["Restore peripherals"]
    M --> N["Power-on ARM<br/>POWUP→POWOK→ISPOW→MEMREP→…"]
    N --> O["Restore VPU regs · return to caller"]
```

The **primary** resume path is the one above — the VPU never actually resets, so it continues straight through C code. `resume.S` is the **secondary** path: it handles a hard VPU reset by validating a magic-numbered state blob saved at a fixed SDRAM address (`0x1FF00000`, just under the 512 MB top) and restoring registers from scratch.

For the bit-level sequences (self-refresh entry/exit, PLL relock retries, PM_PROC state machine), see the deep-dive docs linked under [📚 Docs](#-docs).

### Project layout

```
vc4-suspend/
├── src/                      # our suspend-to-RAM implementation
│   ├── suspend.c             # full suspend orchestration        (1240 lines)
│   ├── resume.S              # atomic reg save + reset-resume     (306 lines)
│   ├── state.h               # state struct + 12 offset asserts   (216 lines)
│   ├── boot_suspend_hook.c   # boot-path integration hooks        (140 lines)
│   ├── boot_suspend_hook.h
│   └── tests/                # in-tree VC4 unit tests
├── upstream/                 # submodule: librerpi/rpi-open-firmware
├── scripts/                  # toolchain setup, build, flash, serial monitor
├── sd-card/                  # config.txt + cmdline.txt for the boot partition
├── docs/                     # journal, register map, SDRAM flow walkthroughs
├── Dockerfile                # multi-stage: vc4 toolchain → bootcode.bin
└── Makefile                  # build orchestration (docker + native)
```

---

## 📚 Docs

Deep hardware detail lives in [`docs/`](docs/) rather than here:

- **[docs/JOURNAL.md](docs/JOURNAL.md)** — chronological experiment log: every session, discovery, and bug.
- **[docs/register-map.md](docs/register-map.md)** — annotated BCM2835/BCM2710 register map for every domain touched (GPIO, VPU IC0/IC1, SDRAM controller + PHY, clock manager, power management, ARM control). Records ~22 register corrections verified against Broadcom's auto-generated headers.
- **[docs/sdram-init-flow.md](docs/sdram-init-flow.md)** — step-by-step walkthrough of upstream `sdram.c`, annotated with exactly what self-refresh *entry* and *exit* need versus a cold boot.

---

## ⚠️ Status

**Code-complete through Phase 5. All objects compile clean under `-Wall -Werror`. Awaiting first hardware boot.**

| Phase | Scope | State |
|---|---|---|
| 0 | VC4 toolchain, Docker build, upstream submodule | ✅ done |
| 1 | Boot-flow tracing, register/clock-tree mapping | ✅ done |
| 2 | SDRAM self-refresh entry/exit + pattern test | ✅ code-complete (unmeasured) |
| 3 | VPU scalar register save/restore | ✅ code-complete (unverified on HW) |
| 4 | GPIO3 wake + VPU `sleep` | ✅ code-complete (unmeasured) |
| 5 | Full suspend → resume integration | ✅ code-complete (no end-to-end timing yet) |
| 6 | Linux integration (mailbox suspend trigger, warm-boot) | 🚧 stretch / not started |

Everything from Phase 2 onward is verified by compilation and unit tests only — the current, quiescent, and wake currents, plus end-to-end reliability, remain open until first silicon bring-up.

---

## 🔗 References

- [librerpi/rpi-open-firmware](https://github.com/librerpi/rpi-open-firmware) — upstream open-source VPU firmware this builds on
- [itszor/vc4-toolchain](https://github.com/itszor/vc4-toolchain) — `vc4-elf-gcc` cross-compiler
- [hermanhermitage/videocoreiv](https://github.com/hermanhermitage/videocoreiv) — VideoCore IV ISA docs and register maps
- [BCM2835 ARM Peripherals](https://www.raspberrypi.org/documentation/hardware/raspberrypi/bcm2835/BCM2835-ARM-Peripherals.pdf) — official peripheral datasheet
- [Broadcom Patent US20110264902A1](https://patents.google.com/patent/US20110264902A1) — VPU suspend-to-SDRAM technique (expired 2017)

---

## 🤝 Contributing

This is an experimental, hardware-dependent project — contributions are welcome but bring-up is bottlenecked on physical Pi Zero 2W access. Open an issue first to discuss scope. See [`docs/JOURNAL.md`](docs/JOURNAL.md) for the current state of experiments before starting.

---

## 📄 License

There is **no `LICENSE` file** at the repository root. By their own headers, the files in [`src/`](src/) are **GPL-2.0-or-later**, derived from rpi-open-firmware. The Broadcom headers vendored under `upstream/common/broadcom/` are **BSD-3-Clause**. Add a top-level `LICENSE` before redistributing.
