#!/usr/bin/env bash
# =============================================================================
# flash-sd.sh — Flash bootcode.bin and config to SD card
# =============================================================================
# Usage: ./scripts/flash-sd.sh /Volumes/boot
#    or: make flash SD=/Volumes/boot
#
# The SD card must be formatted as FAT32 and mounted.
# For Pi Zero 2W with rpi-open-firmware, the card needs:
#   - bootcode.bin  (our custom VPU firmware)
#   - config.txt    (minimal GPU config)
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$ROOT/build"
SD_CARD_DIR="$ROOT/sd-card"
BOOTCODE="$BUILD_DIR/bootcode.bin"

# ---------------------------------------------------------------------------
# Validate arguments
# ---------------------------------------------------------------------------
if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <sd-card-mount-point>"
  echo ""
  echo "Examples:"
  echo "  macOS:  $0 /Volumes/boot"
  echo "  Linux:  $0 /media/$USER/boot"
  exit 1
fi

SD_MOUNT="$1"

if [[ ! -d "$SD_MOUNT" ]]; then
  echo "ERROR: Mount point '$SD_MOUNT' does not exist."
  echo ""
  echo "Insert SD card and check mount point:"
  echo "  macOS: ls /Volumes/"
  echo "  Linux: lsblk"
  exit 1
fi

if [[ ! -f "$BOOTCODE" ]]; then
  echo "ERROR: bootcode.bin not found at $BOOTCODE"
  echo "Run 'make' first to build."
  exit 1
fi

# ---------------------------------------------------------------------------
# Confirm
# ---------------------------------------------------------------------------
echo "=== Flash SD Card ==="
echo "Source:  $BOOTCODE ($(wc -c < "$BOOTCODE") bytes)"
echo "Target:  $SD_MOUNT"
echo ""
echo "Files to copy:"
echo "  bootcode.bin  <- $BOOTCODE"
[[ -f "$SD_CARD_DIR/config.txt" ]]  && echo "  config.txt    <- $SD_CARD_DIR/config.txt"
[[ -f "$SD_CARD_DIR/cmdline.txt" ]] && echo "  cmdline.txt   <- $SD_CARD_DIR/cmdline.txt"
echo ""
read -p "Proceed? [y/N] " -n 1 -r
echo

if [[ ! $REPLY =~ ^[Yy]$ ]]; then
  echo "Aborted."
  exit 0
fi

# ---------------------------------------------------------------------------
# Flash
# ---------------------------------------------------------------------------
echo "Copying bootcode.bin..."
cp "$BOOTCODE" "$SD_MOUNT/bootcode.bin"

if [[ -f "$SD_CARD_DIR/config.txt" ]]; then
  echo "Copying config.txt..."
  cp "$SD_CARD_DIR/config.txt" "$SD_MOUNT/config.txt"
fi

if [[ -f "$SD_CARD_DIR/cmdline.txt" ]]; then
  echo "Copying cmdline.txt..."
  cp "$SD_CARD_DIR/cmdline.txt" "$SD_MOUNT/cmdline.txt"
fi

# Sync to ensure writes are flushed
sync

echo ""
echo "=== Flash complete ==="
echo "Files on $SD_MOUNT:"
ls -la "$SD_MOUNT"/{bootcode.bin,config.txt,cmdline.txt} 2>/dev/null || true
echo ""
echo "Safe to eject the SD card."
