# SDRAM Initialization Flow — Annotated

> Step-by-step walkthrough of `sdram.c` from rpi-open-firmware.
> Understanding this is essential for implementing self-refresh entry/exit.

## Overview

The SDRAM init in `sdram.c` follows this high-level flow:

```
reset_with_timing()
  ├── Configure SDRAM address mapping (SD_SA, SD_SB, SD_SC)
  ├── Set timing parameters (SD_PT1, SD_PT2, SD_MRT)
  ├── Initialize DDR PLL (APHY_CSR_DDR_PLL_*)
  │     ├── Assert PLL reset
  │     ├── Configure VCO frequency
  │     ├── Set M-divider
  │     ├── De-assert PLL reset
  │     └── Wait for PLL lock
  ├── Initialize PHY (DPHY_CSR_*)
  │     ├── Set DQ delay trims
  │     └── Calibrate write paths
  ├── Enable SDRAM clock (CM_SDCCTL)
  ├── Issue LPDDR2 MR commands
  │     ├── MR63: Reset
  │     ├── MR10: Calibration
  │     ├── MR1: Device feature (BL=8, etc.)
  │     ├── MR2: Device feature (RL/WL)
  │     └── MR3: I/O config
  └── Controller ready (SD_CS clear)
```

## Key Functions

### `reset_with_timing()`
- **Location:** `upstream/firmware/sdram.c`
- **Purpose:** Full SDRAM initialization from cold start
- **Why it matters:** We need the REVERSE of part of this for self-refresh exit
  - Self-refresh exit does NOT need MR commands (SDRAM retains mode register state)
  - Self-refresh exit DOES need PLL re-lock and clock un-gate
  - Self-refresh exit MIGHT need PHY recalibration (TBD — test empirically)

### DDR PLL Init Sequence (from `reset_with_timing`)

```c
// 1. Assert PLL reset
APHY_CSR_DDR_PLL_GLOBAL_RESET = PLL_GLOBAL_RESET_SET;

// 2. Configure VCO
APHY_CSR_DDR_PLL_VCO_FREQ_CNTL0 = <freq_value>;
APHY_CSR_DDR_PLL_VCO_FREQ_CNTL1 = <freq_value>;
APHY_CSR_DDR_PLL_MDIV = <divider>;

// 3. De-assert PLL reset
APHY_CSR_DDR_PLL_GLOBAL_RESET = 0;

// 4. Wait for PLL lock
while (!(APHY_CSR_DDR_PLL_LOCK_STATUS & LOCKED)) { }
```

### What Self-Refresh Exit Needs

| Step | Cold Boot | Self-Refresh Exit | Status |
|------|-----------|-------------------|--------|
| PLL re-lock | YES | YES (3 retries) | ✅ Implemented |
| DLL restart | YES | YES (3 retries, OMAP3 kick) | ✅ Implemented |
| PHY PVT recal | YES | YES (DPHY + APHY) | ✅ Implemented |
| Clock un-gate | YES | YES (upstream clkman match) | ✅ Implemented |
| Clear STBY_SET | N/A | YES | ✅ Implemented |
| ZQ calibration | YES | YES (JEDEC-mandated) | ✅ Implemented |
| SDRAM mem test | NO | YES (8 patterns × 64 words) | ✅ Implemented |
| MR restore | YES | YES (MR2 + MR3 only) | ✅ Implemented |
| MR full init | YES | NO | N/A (SDRAM retains) |
| Address config | YES | NO | N/A (controller retains) |
| Timing params | YES | NO | N/A (controller retains) |

### Implemented Self-Refresh Exit (in `suspend.c` → `sdram_exit_selfrefresh`)

The implemented sequence follows the conservative "full relock" path, plus
JEDEC-mandated ZQ recalibration and a post-lock memory integrity test.

```
sdram_exit_selfrefresh()
    │
    ├── 1. PHY Reset
    │     SD_PHYC |= PHYRST; delay; SD_PHYC &= ~PHYRST
    │
    ├── 2. DDR PLL Relock (3 retries)
    │     ├── Assert PLL reset → restore VCO freq/mdiv → deassert reset
    │     ├── Poll PLL_LOCK_STATUS (bit 16) with timeout
    │     └── On timeout: retry up to 3× before fatal error
    │
    ├── 3. DLL Restart with OMAP3-style kick (3 retries)
    │     ├── Assert DPHY DQ DLL reset → deassert
    │     ├── Set APHY BIST ctrl = 0x30 (DLL mode) → 0x00
    │     ├── Poll DPHY MSTR_DLL_LOCK_STAT (== 0xFFFF) with timeout
    │     ├── On timeout: "kick" — toggle APHY PHY_BIST_CNTRL_SPR 0x30→0x00
    │     └── Retry up to 3× before fatal error
    │
    ├── 4. SDRAM Clock Un-gate (matching upstream `sdram.c`)
    │     ├── CM_SDCCTL |= ENAB
    │     ├── Poll CM_SDCCTL & ACCPT_SET
    │     ├── CM_SDCCTL |= UPDATE_SET
    │     └── Poll CM_SDCCTL & ACCPT_SET again
    │
    ├── 5. Exit Self-Refresh
    │     ├── SD_CS &= ~STBY_SET
    │     ├── SD_CS |= EN
    │     └── Wait for SDUP (bit 15) — fatal watchdog reset on timeout
    │
    ├── 6. ZQ Recalibration (JEDEC-mandated after self-refresh)
    │     sdram_zq_calibration():
    │     ├── PVT Compensation (DPHY + APHY)
    │     │     ├── DPHY: write BIST_pvt (0x20), trigger DQ_PVT_COMP_CTRL, poll STATUS
    │     │     └── APHY: trigger ADDR_PVT_COMP_CTRL, poll STATUS
    │     ├── ZQ Calibration command via SD_MR port
    │     │     └── write_mr(LPDDR2_MR_CALIBRATION, 0, HI_Z) → poll DONE
    │     └── Mode Register Restore
    │           ├── write_mr(MR_DEVICE_FEATURE_2, saved.mr2, 0) — RL/WL
    │           └── write_mr(MR_IO_CONFIG, saved.mr3, 0) — drive strength
    │
    └── 7. SDRAM Pattern Test (catch marginal lock failures)
          sdram_mem_test():
          ├── 8 patterns: 0xA5A5A5A5, 0x5A5A5A5A, 0xFFFFFFFF, 0x00000000,
          │                0x12345678, 0xDEADC0DE, 0x55AA55AA, 0xAA55AA55
          ├── Write 64 words per pattern, read back and verify
          └── On mismatch → fatal watchdog reset
```

### Self-Refresh Entry (in `suspend.c` → `sdram_enter_selfrefresh`)

```
sdram_enter_selfrefresh()
    ├── 1. Wait SDRAM idle: poll SD_CS & IDLE_SET
    ├── 2. SD_CS |= STBY_SET (enter self-refresh)
    ├── 3. SD_CS &= ~EN (disable controller)
    ├── 4. Gate SDRAM clock: CM_SDCCTL &= ~ENAB → poll ACCPT → UPDATE → poll ACCPT
    └── 5. DDR PLL power-down: APHY_CSR_DDR_PLL_PWRDWN = 1
```

## Remaining Experimental Steps

- [ ] Docker build: complete bootcode.bin build via `docker build -t rpi-firmware .`
- [ ] First hardware boot: run `suspend_dump_registers()` to capture actual register values
- [ ] Measure current at each suspend stage (idle → self-refresh → PLL off → VPU sleep)
- [ ] Tune SDRAM timing on real hardware if pattern test fails
- [ ] Test if PLL VCO frequency save/restore values match cold-boot values
- [ ] 100-cycle reliability test
