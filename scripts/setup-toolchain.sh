#!/usr/bin/env bash
# =============================================================================
# setup-toolchain.sh — Build VC4 + ARM cross-compilers
# =============================================================================
# This takes 30-60 minutes on first run. Go grab coffee.
#
# Prerequisites (Ubuntu/Debian):
#   sudo apt-get build-dep gcc-6
#   sudo apt-get install cmake texinfo libgmp-dev libmpc-dev libmpfr-dev \
#     flex bison gcc-arm-none-eabi guile-1.8
#
# Prerequisites (macOS):
#   brew install gcc cmake texinfo gmp libmpc mpfr flex bison
#   brew install gcc-arm-none-eabi   (or: brew install --cask gcc-arm-embedded)
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
TOOLCHAIN_DIR="$ROOT/toolchain"

echo "=== VC4 Toolchain Setup ==="
echo "Root:      $ROOT"
echo "Toolchain: $TOOLCHAIN_DIR"
echo ""

# ---------------------------------------------------------------------------
# Detect OS
# ---------------------------------------------------------------------------
OS="$(uname -s)"
echo "Detected OS: $OS"

if [[ "$OS" == "Darwin" ]]; then
  echo ""
  echo "macOS detected. Checking Homebrew dependencies..."

  # gcc@6 and guile18 are no longer in Homebrew; modern GCC and guile work fine
  BREW_DEPS=(gcc cmake texinfo gmp libmpc mpfr flex bison)
  MISSING=()
  for dep in "${BREW_DEPS[@]}"; do
    if ! brew list "$dep" &>/dev/null; then
      MISSING+=("$dep")
    fi
  done

  if [[ ${#MISSING[@]} -gt 0 ]]; then
    echo "Missing Homebrew packages: ${MISSING[*]}"
    echo "Install with: brew install ${MISSING[*]}"
    echo ""
    read -p "Install now? [y/N] " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
      brew install "${MISSING[@]}"
    else
      echo "Aborting. Install dependencies first."
      exit 1
    fi
  else
    echo "All Homebrew dependencies installed."
  fi

  # On Apple Silicon, ensure Homebrew lib/include paths are visible to configure
  # Avoid trailing colons — GCC configure treats empty segment as "current dir"
  if [[ -d "/opt/homebrew" ]]; then
    export CPATH="/opt/homebrew/include${CPATH:+:$CPATH}"
    export LIBRARY_PATH="/opt/homebrew/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
  fi
fi

# ---------------------------------------------------------------------------
# Check ARM toolchain
# ---------------------------------------------------------------------------
echo ""
echo "=== Checking ARM toolchain ==="
if command -v arm-none-eabi-gcc &>/dev/null; then
  echo "arm-none-eabi-gcc found: $(arm-none-eabi-gcc --version | head -1)"
else
  echo "WARNING: arm-none-eabi-gcc not found."
  if [[ "$OS" == "Linux" ]]; then
    echo "Install with: sudo apt-get install gcc-arm-none-eabi"
  elif [[ "$OS" == "Darwin" ]]; then
    echo "Install with: brew install gcc-arm-none-eabi"
  fi
  echo "The ARM toolchain is needed for the ARM chainloader stage."
  echo "Continuing with VC4 toolchain build..."
fi

# ---------------------------------------------------------------------------
# Clone and build VC4 toolchain
# ---------------------------------------------------------------------------
mkdir -p "$TOOLCHAIN_DIR"

VC4_DIR="$TOOLCHAIN_DIR/vc4-toolchain"
VC4_GCC="$VC4_DIR/prefix/bin/vc4-elf-gcc"

if [[ -x "$VC4_GCC" ]]; then
  echo ""
  echo "=== VC4 toolchain already built ==="
  echo "Compiler: $VC4_GCC"
  "$VC4_GCC" --version | head -1
  echo ""
  echo "To rebuild, delete $VC4_DIR and run again."
  exit 0
fi

echo ""
echo "=== Cloning vc4-toolchain ==="
if [[ -d "$VC4_DIR" ]]; then
  echo "Directory exists, pulling latest..."
  cd "$VC4_DIR" && git pull
else
  git clone --recursive https://github.com/itszor/vc4-toolchain.git "$VC4_DIR"
fi

echo ""
echo "=== Building VC4 toolchain (this takes 30-60 minutes) ==="
echo "Started at: $(date)"
cd "$VC4_DIR"
./build-all.sh 2>&1 | tee "$TOOLCHAIN_DIR/vc4-build.log"
echo "Finished at: $(date)"

# ---------------------------------------------------------------------------
# Verify
# ---------------------------------------------------------------------------
echo ""
echo "=== Verifying VC4 toolchain ==="
if [[ -x "$VC4_GCC" ]]; then
  echo "SUCCESS: $VC4_GCC"
  "$VC4_GCC" --version | head -1
else
  echo "FAILED: $VC4_GCC not found after build."
  echo "Check build log: $TOOLCHAIN_DIR/vc4-build.log"
  exit 1
fi

echo ""
echo "=== Toolchain setup complete ==="
echo ""
echo "Add to PATH:"
echo "  export PATH=\"$VC4_DIR/prefix/bin:\$PATH\""
