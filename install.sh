#!/usr/bin/env bash
# install.sh — Install all dependencies for the ICE40 network tap project
#
# Tested on: Raspberry Pi Zero 2W / Pi 4  (Debian Bookworm / Bullseye)
# Run with:  bash install.sh
set -euo pipefail

BOLD='\033[1m'; RESET='\033[0m'; GRN='\033[0;32m'; CYN='\033[0;36m'

info() { echo -e " ${CYN}=>${RESET} $*"; }
ok()   { echo -e " ${GRN}✓${RESET}  $*"; }

info "Updating package lists..."
sudo apt-get update -qq

# ── FPGA toolchain ─────────────────────────────────────────────────────────────
info "Installing FPGA toolchain (yosys, nextpnr-ice40, icestorm, flashrom)..."
sudo apt-get install -y \
    yosys \
    nextpnr-ice40 \
    fpga-icestorm \
    flashrom

# ── Simulation ─────────────────────────────────────────────────────────────────
info "Installing simulation tools (iverilog, gtkwave)..."
sudo apt-get install -y \
    iverilog \
    gtkwave

# ── Python SPI reader ──────────────────────────────────────────────────────────
info "Installing Python SPI library..."
sudo apt-get install -y python3-spidev

# ── SPI interface ──────────────────────────────────────────────────────────────
info "Enabling SPI interface..."
if ! grep -q "^dtparam=spi=on" /boot/config.txt 2>/dev/null && \
   ! grep -q "^dtparam=spi=on" /boot/firmware/config.txt 2>/dev/null; then
    # Try both Pi OS config paths
    if [[ -f /boot/firmware/config.txt ]]; then
        echo "dtparam=spi=on" | sudo tee -a /boot/firmware/config.txt
    else
        echo "dtparam=spi=on" | sudo tee -a /boot/config.txt
    fi
    info "SPI enabled in config.txt — reboot required"
else
    ok "SPI already enabled"
fi

# ── Verify ─────────────────────────────────────────────────────────────────────
echo
info "Checking installed tools..."
for tool in yosys nextpnr-ice40 icepack flashrom iverilog python3; do
    if command -v "$tool" &>/dev/null; then
        ok "$tool  $(command -v $tool)"
    else
        echo -e " ✗  $tool  NOT FOUND"
    fi
done

python3 -c "import spidev; print(' \033[0;32m✓\033[0m  python3-spidev')" 2>/dev/null \
    || echo -e " ✗  python3-spidev  NOT FOUND"

echo
ok "Done — if SPI was just enabled, reboot now:"
echo -e "  ${BOLD}sudo reboot${RESET}"
