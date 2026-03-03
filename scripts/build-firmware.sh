#!/bin/bash
# =============================================================================
# build-firmware.sh — Build bootcode.bin with suspend support
# =============================================================================
# Builds everything needed without Nix:
#   1. libcommon.a (vc4 for firmware, arm for chainloader)
#   2. libnotc.a (arm for chainloader)
#   3. libtlsf.a (arm for chainloader)
#   4. Our suspend objects (vc4)
#   5. arm_chainloader (arm → binary blob)
#   6. firmware + suspend → bootcode.bin
#
# All build output goes to /tmp/rpi-build-*.log to avoid VS Code crashes.
# =============================================================================

set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM="$ROOT/upstream"
VC4_PREFIX="$ROOT/toolchain/vc4-toolchain/prefix"
BUILD="$ROOT/build"
LOGDIR="/tmp/rpi-build"

# Sysroots for installed libraries
VC4_SYSROOT="$BUILD/vc4-sysroot"
ARM_SYSROOT="$BUILD/arm-sysroot"

# Tools
VC4_CC="$VC4_PREFIX/bin/vc4-elf-gcc"
VC4_AR="$VC4_PREFIX/bin/vc4-elf-ar"
VC4_OBJCOPY="$VC4_PREFIX/bin/vc4-elf-objcopy"
ARM_CC="arm-none-eabi-gcc"
ARM_AR="arm-none-eabi-ar"
ARM_OBJCOPY="arm-none-eabi-objcopy"

# macOS sed compat
SED="$(command -v gsed || echo sed)"

mkdir -p "$BUILD" "$LOGDIR" "$VC4_SYSROOT/lib" "$VC4_SYSROOT/include" \
         "$ARM_SYSROOT/lib" "$ARM_SYSROOT/include"

log() { echo "=== $1 ==="; }
die() { echo "FAILED: $1 — see $2"; exit 1; }

# --------------------------------------------------------------------------
# Step 1: Build libcommon.a for VC4 (firmware needs it)
# --------------------------------------------------------------------------
log "Step 1/6: libcommon.a (vc4)"
(
  cd "$UPSTREAM/common"
  make clean >/dev/null 2>&1 || true
  CC="$VC4_CC" AR="$VC4_AR" BAREMETAL=1 make libcommon.a
  cp libcommon.a "$VC4_SYSROOT/lib/"
  cp -r include/* "$VC4_SYSROOT/include/"
  cp hardware.h "$VC4_SYSROOT/include/"
) > "$LOGDIR/01-libcommon-vc4.log" 2>&1 || die "libcommon (vc4)" "$LOGDIR/01-libcommon-vc4.log"
echo "  OK ($(tail -1 "$LOGDIR/01-libcommon-vc4.log"))"

# --------------------------------------------------------------------------
# Step 2: Build libcommon.a for ARM (chainloader needs it)
# --------------------------------------------------------------------------
log "Step 2/6: libcommon.a (arm)"
(
  cd "$UPSTREAM/common"
  make clean >/dev/null 2>&1 || true
  CC="$ARM_CC" AR="$ARM_AR" BAREMETAL=1 targetArch=arm32 make libcommon.a
  cp libcommon.a "$ARM_SYSROOT/lib/"
  cp -r include/* "$ARM_SYSROOT/include/"
  cp hardware.h "$ARM_SYSROOT/include/"
) > "$LOGDIR/02-libcommon-arm.log" 2>&1 || die "libcommon (arm)" "$LOGDIR/02-libcommon-arm.log"
echo "  OK"

# --------------------------------------------------------------------------
# Step 3: Build libnotc.a + libtlsf.a for ARM
# --------------------------------------------------------------------------
log "Step 3/6: libnotc.a + libtlsf.a (arm)"
(
  cd "$UPSTREAM/notc"
  make clean >/dev/null 2>&1 || true
  CC="$ARM_CC" AR="$ARM_AR" make libnotc.a
  cp libnotc.a "$ARM_SYSROOT/lib/"

  cd "$UPSTREAM/tlsf"
  make clean >/dev/null 2>&1 || true
  CC="$ARM_CC" AR="$ARM_AR" make libtlsf.a
  cp libtlsf.a "$ARM_SYSROOT/lib/"
) > "$LOGDIR/03-notc-tlsf.log" 2>&1 || die "notc/tlsf" "$LOGDIR/03-notc-tlsf.log"
echo "  OK"

# --------------------------------------------------------------------------
# Step 4: Build our suspend objects (vc4)
# --------------------------------------------------------------------------
log "Step 4/6: suspend objects (vc4)"
(
  cd "$ROOT"
  PATH="$VC4_PREFIX/bin:$PATH" make suspend-objs
) > "$LOGDIR/04-suspend-objs.log" 2>&1 || die "suspend objects" "$LOGDIR/04-suspend-objs.log"
echo "  OK (suspend.o + resume.o + boot_suspend_hook.o)"

# --------------------------------------------------------------------------
# Step 5: Build arm_chainloader
# --------------------------------------------------------------------------
log "Step 5/6: arm_chainloader"
(
  cd "$UPSTREAM/arm_chainloader"
  make clean >/dev/null 2>&1 || true

  # Fix GNU sed → gsed for macOS
  if [ "$SED" != "sed" ]; then
    # Temporarily patch Makefile to use gsed
    "$SED" -i 's/\bsed /gsed /g' Makefile
  fi

  CC="$ARM_CC" \
  CXX="arm-none-eabi-g++" \
  AS="arm-none-eabi-as" \
  AR="$ARM_AR" \
  OBJCOPY="$ARM_OBJCOPY" \
  CFLAGS_EXTRA="-I$ARM_SYSROOT/include -I$UPSTREAM/common" \
  LDFLAGS_EXTRA="-L$ARM_SYSROOT/lib" \
  make build/arm_chainloader.bin

  # Restore Makefile if patched
  if [ "$SED" != "sed" ]; then
    "$SED" -i 's/\bgsed /sed /g' Makefile
  fi
) > "$LOGDIR/05-chainloader.log" 2>&1 || die "arm_chainloader" "$LOGDIR/05-chainloader.log"
echo "  OK"

# --------------------------------------------------------------------------
# Step 6: Build firmware → bootcode.bin
# --------------------------------------------------------------------------
log "Step 6/6: firmware → bootcode.bin"
(
  cd "$UPSTREAM/firmware"
  make clean >/dev/null 2>&1 || true

  # Fix GNU sed → gsed for macOS
  if [ "$SED" != "sed" ]; then
    "$SED" -i 's/\bsed /gsed /g' Makefile
  fi

  PATH="$VC4_PREFIX/bin:$PATH" \
  CC="$VC4_CC" \
  CXX="vc4-elf-g++" \
  AR="$VC4_AR" \
  OBJCOPY="$VC4_OBJCOPY" \
  CFLAGS_EXTRA="-I$VC4_SYSROOT/include -I$UPSTREAM/common" \
  LDFLAGS_EXTRA="-L$VC4_SYSROOT/lib" \
  make build/bootcode.bin

  # Restore Makefile
  if [ "$SED" != "sed" ]; then
    "$SED" -i 's/\bgsed /sed /g' Makefile
  fi
) > "$LOGDIR/06-firmware.log" 2>&1 || die "firmware" "$LOGDIR/06-firmware.log"
echo "  OK"

# --------------------------------------------------------------------------
# Done
# --------------------------------------------------------------------------
cp "$UPSTREAM/firmware/build/bootcode.bin" "$BUILD/bootcode.bin"
echo ""
echo "=== BUILD COMPLETE ==="
echo "Output: $BUILD/bootcode.bin ($(wc -c < "$BUILD/bootcode.bin") bytes)"
echo "Logs:   $LOGDIR/"
