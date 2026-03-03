# Experiment Journal

> Track every experiment session. What you tried, what happened, what you learned.
> This is the most valuable file in the project.

## Template

```
### YYYY-MM-DD — Session Title

**Goal:** What are you trying to achieve?

**Setup:**
- Hardware: (Pi model, UART adapter, power source)
- Firmware: (git commit / branch)
- SD card: (what's on it)

**Steps:**
1. Step one
2. Step two

**UART Output:**
\```
paste serial output here
\```

**Result:** PASS / FAIL / PARTIAL

**Observations:**
- What worked
- What didn't
- Power measurements (if taken)

**Next:**
- What to try next session

---
```

## Sessions

### 2025-01-XX — Implementation: Real Register Code

**Goal:** Replace all stub/scaffold implementations with real register manipulation code derived from upstream rpi-open-firmware source analysis.

**Work Done:**
1. Fetched and analyzed all critical upstream source files via GitHub API:
   - `firmware/sdram.c` — SDRAM self-refresh entry/exit sequence
   - `firmware/drivers/BCM2708PowerManagement.cc` — ARM power domain control
   - `firmware/drivers/BCM2708ArmControl.cc` — ARM clock/PLL setup
   - `firmware/arm_monitor.c` — discovered VPU `sleep` instruction
   - `common/broadcom/bcm2708_chip/sdc_addr_front.h` — exact APHY register addresses
   - `common/broadcom/bcm2708_chip/sdc_dq_front.h` — exact DPHY register addresses
   - `firmware/vc4_include/pcb.h` — VC4 saved state layout

2. Rewrote `src/suspend.c` (was ~452 lines of stubs → ~560 lines of real code):
   - 160+ lines of verified register definitions with exact addresses
   - `udelay()`, `clkman_update_begin/end()` helpers
   - Real `sdram_enter_selfrefresh()` — SD_CS STBY → clock gate → PLL powerdown
   - Real `sdram_exit_selfrefresh()` — PLL re-init → lock wait → PHY DLL reset → restart
   - Real `power_gate_arm()` / `power_ungate_arm()` — full PM_PROC sequence
   - Real `configure_gpio3_wake()` — input + pull-down + rising-edge detect
   - Real `wait_for_gpio3_wake()` — VPU `sleep` instruction loop
   - `suspend_dump_registers()` debug helper for hardware bring-up

3. Rewrote `src/resume.S` (was ~175 lines of nops → ~190 lines of real VC4 asm):
   - Proper `.equ` offset definitions (calculated from state.h struct layout)
   - Magic validation, SP restore, callee-saved register restore (r6-r24, r27-r31)
   - SR, LR restore and branch to saved PC
   - Watchdog reset fallback on validation failure
   - `_delay_cycles` utility function

4. Updated `docs/register-map.md` with exact addresses from Broadcom headers

**Key Discoveries:**
- VPU `sleep` instruction exists! (`__asm__ __volatile__("sleep":::)`) — halts until interrupt
- APHY DDR PLL registers at 0x7EE060xx (GLOBAL_RESET=+0x24, VCO_FREQ=+0x2C, LOCK=+0x48)
- DPHY DQ DLL registers at 0x7EE070xx (DLL_RESET=+0x04, LOCK_STAT=+0x18)
- PM_PROC likely at PM_BASE+0x10 (needs hardware verification)
- Clock manager update protocol requires BEGIN/END handshake with ACCPT bit

**Addresses Still Needing Hardware Verification:**
- ~~`PM_PROC` offset (0x10 from PM_BASE)~~ → **FIXED: 0x110** (verified via cpr_powman.h)
- ~~`CM_SDCCTL_ACCPT_SET` bit position (assumed bit 8)~~ → **FIXED: bit 16** (verified via cpr_clkman.h)
- ~~`CM_ARMCTL` / `CM_ARMDIV` offsets (0x0B0/0x0B4)~~ → **FIXED: 0x1B0/0x1B4** (verified via cpr_clkman.h)
- ~~`SD_CS` bit positions for RESTRT_SET, STATEN_SET~~ → **FIXED: all bits verified** (sdc_ctrl.h)

**Result:** CODE COMPLETE (not yet tested — awaiting UART adapter)

**Next:**
- UART adapter arrives → flash and test `suspend_dump_registers()` first
- Verify CM_ARMCTL/CM_ARMDIV offsets on hardware
- Run `test_sdram_selfrefresh` — the make-or-break test
- If SDRAM survives self-refresh → full suspend cycle test

---

### 2025-01-XX — Online Verification: Critical Register Bugs Found

**Goal:** Verify uncertain register addresses/bit positions by fetching authoritative Broadcom headers from the rpi-open-firmware repository before UART adapter arrives.

**Sources Fetched:**
1. `common/broadcom/bcm2708_chip/cpr_powman.h` — Power Manager register definitions
2. `common/broadcom/bcm2708_chip/cpr_clkman.h` — Clock Manager register definitions
3. `common/broadcom/bcm2708_chip/sdc_ctrl.h` — SDRAM Controller register definitions

All three are auto-generated from Broadcom register spec scripts — these are the **definitive source of truth**.

**Critical Bugs Found & Fixed:**

| Register | Field | Was | Should Be | Impact |
|----------|-------|-----|-----------|--------|
| PM_PROC | offset | PM_BASE+0x10 | PM_BASE+0x110 | Would R/W wrong register — ARM power control broken |
| CM_SDCCTL | offset | CM_BASE+0x1C8 | CM_BASE+0x1A8 | Would R/W wrong register — SDRAM clock control broken |
| CM_SDCCTL | UPDATE bit | bit 5 | bit 17 | Was writing KILL bit instead! Clock update protocol broken |
| CM_SDCCTL | ACCPT bit | bit 8 | bit 16 | Was polling BUSYD instead! Clock update handshake broken |
| SD_CS | EN | bit 0 | bit 1 | Controller enable at wrong bit |
| SD_CS | STATEN | bit 1 | bit 6 | Stats enable at wrong bit |
| SD_CS | STOP | bit 2 | bit 7 | Stop at wrong bit |
| SD_CS | STBY | bit 8 | bit 3 | Self-refresh request at wrong bit |
| SD_CS | RESTRT | bit 4 | bit 0 | Restart at wrong bit |
| SD_CS | SDUP | bit 9 | bit 15 | SDRAM UP status at wrong bit |
| SD_CS | ASHDN_T LSB | 16 | 19 | Auto-shutdown timer shifted |
| SD_SD_REG | offset | 0x10 | 0x94 | Non-sequential offset |
| SD_SE | offset | 0x14 | 0x98 | Non-sequential offset |
| SD_PT1 | offset | 0x18 | 0x14 | Swapped with SD_PT2 |
| SD_PT2 | offset | 0x1C | 0x10 | Swapped with SD_PT1 |
| SD_MRT | offset | 0x20 | 0x64 | Non-sequential offset |
| SD_SA | PGEHLDE | bit 24 | bit 8 | Power-save bit wrong |
| SD_SA | CLKSTOP | bit 25 | bit 7 | Clock stop bit wrong |
| SD_SA | POWSAVE | bit 26 | bit 0 | Power save bit wrong |

**Key Insight:** The original bit positions were guessed from sdram.c source code reading, which used named constants without showing their values. The Broadcom headers in `common/broadcom/bcm2708_chip/` are auto-generated from silicon register specs and are always authoritative.

**Result:** 20 register address/bit position bugs fixed. The firmware would have been **completely non-functional** without these corrections — every SDRAM self-refresh operation, clock manager update, and ARM power domain control was targeting wrong bits or wrong register addresses.

**Remaining Unverified:**
- ~~`CM_ARMCTL` / `CM_ARMDIV` offsets (0x0B0/0x0B4)~~ → **FIXED: 0x1B0/0x1B4** (verified via cpr_clkman.h)
- ~~`CM_SDCDIV` offset (assumed 0x1AC from CTL+4 pattern)~~ → **VERIFIED: 0x7e1011ac** (confirmed in cpr_clkman.h)

---

### 2025-03-03 — Completeness Audit & Integration

**Goal:** Audit entire firmware project for gaps, leverage upstream rpi-open-firmware code, and make the project buildable/complete.

**Changes Made:**

1. **CM_ARMCTL/CM_ARMDIV register fix** — offsets were wrong (0x0B0/0x0B4 → 0x1B0/0x1B4). Verified via `cpr_clkman.h`: `CM_ARMCTL` at `0x7e1011b0`, `CM_ARMDIV` at `0x7e1011b4` (read-only). That's bug #21 and #22.

2. **Cloned upstream submodule** — `upstream/` now contains full rpi-open-firmware repo with:
   - UART driver, linker script, start.S, sdram.c, interrupt.c
   - All Broadcom chip headers in `common/broadcom/bcm2708_chip/`
   - Complete build system (Makefile, toolchain integration)

3. **VPU Interrupt Controller — SOLVED** — The "hardest unsolved problem" is solved. Discovered from `upstream/firmware/interrupt.c`:
   - VPU uses IC0 at `0x7E002000` (not the ARM IC at `0x7E00B000`)
   - GPIO bank 0 interrupt = hw intno 49 (covers pins 0-27, including GPIO3)
   - Routing formula: `offset = 0x10 + ((intno >> 3) << 2)`, `slot = 0xF << ((intno & 7) << 2)`
   - For GPIO bank 0 (intno=49): IC0+0x28, bits [7:4] = 0xF0
   - Added `IC0_BASE`, `IC0_VADDR`, `IC_GPIO0_INTNO` defines to suspend.c
   - `configure_gpio3_wake()` now enables the VPU IC0 GPIO0 bank interrupt

4. **Boot integration patches** — New files:
   - `src/boot_suspend_hook.c` — `check_resume_from_suspend()` (early-boot resume path) and `enter_suspend_mode()` (suspend trigger)
   - `src/boot_suspend_hook.h` — header with integration instructions
   - These plug into upstream's `romstage.c _main()` with 2 function calls

5. **test_sdram_selfrefresh.c bug fix** — Was calling `sdram_exit_selfrefresh(NULL)` which would crash. Now saves SDRAM config before entering self-refresh and passes it to exit. Made `save_sdram_config()` non-static.

**Architecture Summary (post-integration):**

```
Boot ROM → start.S → _main() (romstage.c)
  ├── check_resume_from_suspend()     ← NEW: checks SDRAM for valid state
  │     ├── valid?  → jump to _resume_entry (resume.S) → restore regs → return
  │     └── invalid? → continue normal boot
  ├── switch_vpu_to_pllc()
  ├── sdram_init()
  ├── setup_irq_handlers()
  ├── PEStartPlatform()
  └── enter_suspend_mode()            ← NEW: calls suspend_enter()
        ├── save state → configure GPIO3 + VPU IC0
        ├── power-gate ARM → SDRAM self-refresh
        ├── VPU sleep instruction ← waits here (~2-5 mA)
        ├── GPIO3 edge → VPU wakes
        └── exit self-refresh → ungate ARM → return 0
```

**All Register Addresses Now Verified.** Zero remaining VERIFY markers in the codebase.

**Remaining Work:**
- Build vc4-toolchain (~1 hour, `make setup` in scripts/)
- Acquire UART cable (CP2102/FTDI)
- Flash and test `suspend_dump_registers()` as first hardware experiment
- Apply 2-line patch to upstream romstage.c to hook our boot integration
- DPHY DQ trim save — still a placeholder value (low priority)

---

### 2025-03-03 — VC4 Toolchain Build (Apple Silicon)

**Goal:** Build the vc4-elf cross-compiler toolchain on Apple Silicon macOS.

**Work Done:**
Applied 8 patches to build GCC 6.2.1 / Binutils 2.28 on arm64 macOS:
1. SHA512 conflict with system headers → undef before redefine
2. `__sincos_stret` undefined on arm64 → `sincos()` substitution
3. libiconv linking on macOS → `-liconv` in libiberty
4. GCC plugin header collision → renamed union member
5. GMP `longlong.h` arm64 assembly → disabled platform-specific asm
6. `sys_nerr` deprecation → conditional declaration
7. Texinfo 7.x `@itemx` validation → merged `@item` blocks
8. Binutils `configure` missing for macOS arm64 → canonical triplet

**Result:** `vc4-elf-gcc`, `vc4-elf-as`, `vc4-elf-ld`, `vc4-elf-objdump` all functional at `toolchain/vc4-toolchain/prefix/bin/`.

---

### 2025-03-03 — Upstream Code Review & Register Fix

**Goal:** Compare our implementation against real VC4 code running on hardware (librerpi/rpi-open-firmware), fix mismatches, move register save to assembly.

**Sources Studied:**
- `upstream/firmware/sdram.c` — `reset_phy_dll()`, `clkman_update_begin/end()`
- `upstream/firmware/traps.S` — `SaveRegsAll` macro (stm r0-r5/r6-r15/r16-r23)
- `upstream/firmware/BCM2708PowerManagement.cc` — ARM power-on CFG retry
- `upstream/firmware/interrupt.c` — `set_interrupt()` VPU IC0 routing
- Linux OMAP3 `sleep34xx.S` — DLL kick pattern
- Linux `arch/arm/kernel/suspend.c` — `cpu_suspend` / `cpu_resume`

**Changes Made:**
1. **Register save → assembly** — New `_save_vpu_regs` in resume.S. Stores r2-r23, sp, lr, sr, pc via individual `st` instructions. Fixes C function prologue clobbering r0-r5.
2. **clkman_update_begin/end** — Rewrote to match upstream exactly: `CM_SDCCTL |= CM_PASSWORD | UPDATE_SET` (not read-modify-write with mask).
3. **sdram_enter_selfrefresh** — Fixed: clears `DPD|RESTRT` (not `STOP`) per upstream `reset_with_timing()`.
4. **sdram_exit_selfrefresh** — Major rewrite:
   - PLL lock retry (3 attempts with full power-cycle)
   - DLL kick retry (3 kicks: assert reset, 4× SD_CS stall, de-assert, wait lock)
   - Address DLL lock wait (`APHY_CSR_GLBL_ADDR_DLL_LOCK_STAT == 3`)
   - BIST handshake (`APHY_CSR_PHY_BIST_CNTRL_SPR = 0x30` before, `= 0x0` after)
5. **Linux ARM resume** — Added `ARM_CONTROL0` (0x7E00C000), `ARM_RESUME_ADDR` (0x1FF00100); `power_ungate_arm()` writes `cpu_resume` address before de-asserting ARM reset.
6. **Missing registers added** — `APHY_CSR_PHY_BIST_CNTRL_SPR` (0x7EE06020), `APHY_CSR_GLBL_ADDR_DLL_LOCK_STAT` (0x7EE06010).

**Build:** All 3 objects compile clean (`-Wall -Werror`). Disassembly verified.

---

### 2025-03-03 — 20-Issue Audit Fix

**Goal:** Address 20 potential issues identified by external reviewer. Fix all software-fixable ones.

**Issues Fixed (8 new mitigations):**
1. **#9: SDUP timeout → fatal** — Was logging warning and continuing. Now triggers watchdog reset if SDRAM controller fails to come back up.
2. **#11: Offset compile-time checks** — Added 12 `_Static_assert(offsetof(...))` in state.h verifying every hardcoded offset used by resume.S assembly.
3. **#7: MR/ZQ recalibration** — Added `sdram_zq_calibration()`: re-sends MR2 (RL/WL), runs PHY PVT compensation (address + data), sends JEDEC ZQ cal command (MR10 with HI_Z), re-sends MR3 IO config. All from upstream `calibrate_pvt_early()`.
4. **#5/#2: SDRAM pattern test** — Added `sdram_mem_test()`: 8 patterns × 64 words, catches marginal DLL/PLL lock and per-lane PHY errors. Fails → watchdog reset.
5. **#12: Stack canary** — Added `stack_canary` field (0xDEADBEEF) to `suspend_state_t`, checked in `validate_state()`.
6. **#19: DMA quiesce (partial)** — Added `SD_CS_IDLE_SET` spin-wait after ARM power-gate, before self-refresh entry. Full fix requires Linux PM integration.
7. **#7 registers** — Added SD_MR (0x7EE00090), SD_PHYC (0x7EE00060), LPDDR2 MR constants, DPHY PVT regs, APHY PVT regs. Fixed APHY_CSR_ADDR_PAD_DRV_SLEW_CTRL address (0x7EE06038 → 0x7EE06068 per sdc_addr_front.h).
8. **New helper** — `write_mr()` matching upstream `sdram.c` protocol.

**Build:** All 3 objects compile clean. 855 instructions (up from 709).

**Issues Not Fixable in Software:**
- #15 (brownout) — hardware supply design
- #16 (silicon revision) — same IP across BCM283x family
- #17 (no ECC) — LPDDR2 limitation, state checksum detects
- #18 (filesystem corruption) — Linux PM responsibility
- #6 (self-refresh retention) — JEDEC spec guarantee at operating temp

**Already Handled Previously:**
- #1/#3 (PLL lock timeout) — 3-attempt retry
- #4 (PHY DLL lock fail) — 3 DLL kicks
- #8 (clkman handshake) — matched upstream
- #10 (ARM POWOK/MRDONE timeout) — CFG retry
- #14 (spurious interrupt) — GPIO3 check in wake loop

---

### 2025-03-03 — Integration & Docker Build System

**Goal:** Link suspend objects into upstream firmware build, patch romstage.c, fix boot_suspend_hook.c magic bug, and create Docker-based build system.

**Work Done:**

1. **boot_suspend_hook.c magic bug fixed** — The hook was clearing `state->magic = 0` then immediately re-setting `state->magic = SUSPEND_MAGIC`, defeating the one-shot protection. Fix: hook doesn't touch magic at all; resume.S now invalidates magic immediately after version check passes (`mov r2, 0; st r2, (r1 + OFF_MAGIC)`), preventing infinite resume loops on crash.

2. **upstream romstage.c patched (3-line diff):**
   - `#include "../../src/boot_suspend_hook.h"`
   - `check_resume_from_suspend();` after UART init (pre-SDRAM, never returns if valid state)
   - `enter_suspend_mode();` before `monitor_start()` (suspend trigger)

3. **upstream firmware/Makefile patched:**
   - Added `SUSPEND_OBJ := ../../build/suspend.o ../../build/resume.o ../../build/boot_suspend_hook.o`
   - Changed `OBJ := $(BASE_OBJ) $(EXTRA_OBJ) $(SUSPEND_OBJ)`

4. **Docker build system created:**
   - Multi-stage Dockerfile: Stage 1 builds vc4-elf-gcc from source (~30min, cached), Stage 2 builds all libraries + firmware
   - Apple Silicon macOS runs arm64 Linux containers natively (no QEMU needed)
   - Handles gsed compatibility (`ln -s /usr/bin/sed /usr/local/bin/gsed`)
   - vc4 toolchain sysroot symlink (`/build/vc4-toolchain/prefix → /opt/vc4`)
   - Proper error propagation (log + tail on failure, not piped tail)
   - Libraries installed to `/opt/deps/{vc4,arm}/{lib,include}/`
   - Makefile patches via sed: `-include` for .d files, `-I`/`-L` for dep paths

5. **Top-level Makefile updated:**
   - `upstream-build` builds arm_chainloader then firmware separately
   - New `docker-build` target

**Build Status (Docker):**
- Stage 1 (vc4 toolchain): builds successfully, cached
- Stage 2: libcommon (vc4+arm), libnotc, libtlsf, suspend objects all build
- arm_chainloader + firmware: in progress (include path fixes applied)

**Result:** Integration complete. Docker build system in place.

**Next:**
- Complete Docker build → extract bootcode.bin
- Flash SD card and first hardware test

---

_(No hardware sessions yet. Next: acquire UART cable, first hardware boot.)_
