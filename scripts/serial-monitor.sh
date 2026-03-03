#!/usr/bin/env bash
# =============================================================================
# serial-monitor.sh — Open UART serial console to Pi
# =============================================================================
# Connects to USB-UART adapter at 115200 8N1.
# Auto-detects common USB-UART devices on macOS and Linux.
#
# Usage: ./scripts/serial-monitor.sh [device]
#   e.g.: ./scripts/serial-monitor.sh /dev/ttyUSB0
#
# Wiring (Pi Zero 2W header):
#   Pi GPIO14 (TXD, pin 8)  -> UART RX (white/yellow)
#   Pi GPIO15 (RXD, pin 10) -> UART TX (green)
#   Pi GND    (pin 6)       -> UART GND (black)
#   DO NOT connect UART VCC to Pi — power via USB or battery only
# =============================================================================
set -euo pipefail

BAUD=115200

# ---------------------------------------------------------------------------
# Find serial device
# ---------------------------------------------------------------------------
find_device() {
  local candidates=()

  if [[ "$(uname -s)" == "Darwin" ]]; then
    # macOS: common USB-UART chips
    candidates=(
      /dev/cu.usbserial-*       # FTDI / generic
      /dev/cu.SLAB_USBtoUART*   # CP2102
      /dev/cu.wchusbserial*     # CH340
      /dev/cu.usbmodem*         # various
    )
  else
    # Linux
    candidates=(
      /dev/ttyUSB0
      /dev/ttyUSB1
      /dev/ttyACM0
      /dev/ttyAMA0
    )
  fi

  for pattern in "${candidates[@]}"; do
    for dev in $pattern; do
      if [[ -c "$dev" ]]; then
        echo "$dev"
        return 0
      fi
    done
  done

  return 1
}

# ---------------------------------------------------------------------------
# Use argument or auto-detect
# ---------------------------------------------------------------------------
if [[ $# -ge 1 ]]; then
  DEVICE="$1"
else
  echo "Auto-detecting serial device..."
  if DEVICE=$(find_device); then
    echo "Found: $DEVICE"
  else
    echo "ERROR: No USB-UART device found."
    echo ""
    echo "Check:"
    echo "  1. USB-UART adapter is plugged in"
    echo "  2. Drivers installed (CP2102/CH340/FTDI)"
    echo ""
    echo "Manual usage: $0 /dev/cu.usbserial-XXXX"
    exit 1
  fi
fi

if [[ ! -c "$DEVICE" ]]; then
  echo "ERROR: $DEVICE is not a character device."
  exit 1
fi

# ---------------------------------------------------------------------------
# Pick terminal program
# ---------------------------------------------------------------------------
echo ""
echo "=== Serial Monitor ==="
echo "Device: $DEVICE"
echo "Baud:   $BAUD"
echo "Exit:   Ctrl-A then K (screen) or Ctrl-A then X (minicom)"
echo ""

if command -v screen &>/dev/null; then
  echo "Using: screen"
  exec screen "$DEVICE" "$BAUD"
elif command -v minicom &>/dev/null; then
  echo "Using: minicom"
  exec minicom -D "$DEVICE" -b "$BAUD"
elif command -v picocom &>/dev/null; then
  echo "Using: picocom"
  exec picocom -b "$BAUD" "$DEVICE"
else
  echo "ERROR: No serial terminal found."
  echo "Install one of: screen, minicom, picocom"
  echo ""
  echo "  macOS: brew install minicom"
  echo "  Linux: sudo apt-get install minicom"
  exit 1
fi
