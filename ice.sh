#!/usr/bin/env bash
# ice.sh — ICE40 FPGA workflow menu
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS_FILE="${SCRIPT_DIR}/.ice_settings"

# ── Defaults ──────────────────────────────────────────────────────────────────
PI_HOST="192.168.0.107"
PI_USER="phoenix"
SPI_DEV="/dev/spidev4.0"
SPI_SPEED="1000"
UART_DEV="/dev/ttyAMA0"
UART_BAUD="1000000"
PROJECT="hw"
CRESET_PIN="24"
CDONE_PIN="25"

[[ -f "$SETTINGS_FILE" ]] && source "$SETTINGS_FILE"

# ── Colors ────────────────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
    B='\033[1m'; DIM='\033[2m'; R='\033[0m'
    RED='\033[0;31m'; GRN='\033[0;32m'; YLW='\033[0;33m'; CYN='\033[0;36m'
else
    B=''; DIM=''; R=''; RED=''; GRN=''; YLW=''; CYN=''
fi

info()    { echo -e " ${CYN}=>${R} $*"; }
ok()      { echo -e " ${GRN}✓${R}  $*"; }
err()     { echo -e " ${RED}✗${R}  $*" >&2; }
ask()     { local _p="$1" _v="${2:-REPLY}"; read -rp "$(echo -e " ${YLW}?${R}  ${_p}: ")" "$_v" 2>/dev/null || true; }
pause()   { read -rp "$(echo -e " ${DIM}press enter to continue${R}")" _ 2>/dev/null || true; }
hr()      { echo -e " ${DIM}─────────────────────────────────────${R}"; }

remote()  { ssh "${PI_USER}@${PI_HOST}" "$@"; }
save()    {
    cat > "$SETTINGS_FILE" <<EOF
PI_HOST='${PI_HOST}'
PI_USER='${PI_USER}'
SPI_DEV='${SPI_DEV}'
SPI_SPEED='${SPI_SPEED}'
UART_DEV='${UART_DEV}'
UART_BAUD='${UART_BAUD}'
PROJECT='${PROJECT}'
CRESET_PIN='${CRESET_PIN}'
CDONE_PIN='${CDONE_PIN}'
EOF
}

proj_dir() {
    echo "${SCRIPT_DIR}/${PROJECT}"
}

remote_dir() {
    echo "/home/${PI_USER}/ICE/${PROJECT}"
}

# ── Build ─────────────────────────────────────────────────────────────────────
do_build() {
    [[ "$PROJECT" != "hw" ]] && { err "Build only applies to the 'hw' project"; return 1; }
    local rdir; rdir="$(remote_dir)"
    info "Syncing sources to ${PI_USER}@${PI_HOST}:${rdir} ..."
    remote "mkdir -p ${rdir}"
    rsync -a --exclude 'build/' "$(proj_dir)/" "${PI_USER}@${PI_HOST}:${rdir}/"
    info "Building on Pi..."
    remote "cd ${rdir} && make"
    ok "Build complete → ${rdir}/build/top.bin"
}

# ── Upload ────────────────────────────────────────────────────────────────────
do_upload() {
    [[ "$PROJECT" != "hw" ]] && { err "Upload only applies to the 'hw' project"; return 1; }
    local rdir; rdir="$(remote_dir)"
    local bin="${rdir}/build/top.bin"

    if ! remote "test -f ${bin}" 2>/dev/null; then
        local ans="y"
        ask "No bitstream on Pi — build first? [Y/n]" ans
        [[ "${ans,,}" == "n" ]] && return
        do_build
    fi

    info "Padding bitstream to 2 MB and flashing via ${SPI_DEV} ..."
    remote "
        set -e
        # Assert CRESET (low) to put FPGA into SPI slave / config mode
        if command -v raspi-gpio &>/dev/null; then
            raspi-gpio set ${CRESET_PIN} op dl
        fi

        dd if=/dev/zero bs=2097152 count=1 of=/tmp/ice_image.bin 2>/dev/null
        dd if=${bin} of=/tmp/ice_image.bin conv=notrunc 2>/dev/null
        flashrom -p linux_spi:dev=${SPI_DEV},spispeed=${SPI_SPEED} -w /tmp/ice_image.bin

        # Release CRESET (high) — FPGA loads new bitstream from flash
        if command -v raspi-gpio &>/dev/null; then
            raspi-gpio set ${CRESET_PIN} op dh
            sleep 0.2
            # Check CDONE — goes high when configuration is complete
            cdone=\$(raspi-gpio get ${CDONE_PIN} | grep -o 'level=[01]' | cut -d= -f2)
            if [[ \"\$cdone\" == \"1\" ]]; then
                echo 'CDONE high — FPGA configured successfully'
            else
                echo 'WARNING: CDONE low — FPGA may not have loaded bitstream'
            fi
        fi
    "
    ok "Upload complete"
}

do_build_upload() { do_build && do_upload; }

# ── Simulate ──────────────────────────────────────────────────────────────────
do_simulate() {
    local dir; dir="$(proj_dir)"
    case "$PROJECT" in
        hw)
            info "Running simulation for hw (uses sim/ testbench)..."
            (cd "${SCRIPT_DIR}/sim" && make sim)
            ok "Simulation done — run 'Open waves' to view results"
            ;;
        sim)
            info "Running simulation..."
            (cd "$dir" && make sim)
            ok "Simulation done"
            ;;
        sim_tap)
            echo
            echo -e " ${B}  Simulate sim_tap${R}"
            hr
            echo "  [1] bridge  — phy_bridge testbench"
            echo "  [2] smi     — smi_slave testbench"
            echo "  [3] top     — full system"
            echo "  [4] all     — run all three"
            echo "  [b] back"
            hr
            local sub
            ask "choice" sub
            case "$sub" in
                1) (cd "$dir" && make bridge) ;;
                2) (cd "$dir" && make smi) ;;
                3) (cd "$dir" && make top) ;;
                4) (cd "$dir" && make all) ;;
                b|B) return ;;
                *) err "Unknown option" ;;
            esac
            ok "Simulation done"
            ;;
    esac
}

# ── Open waveforms ────────────────────────────────────────────────────────────
do_waves() {
    local vcd
    case "$PROJECT" in
        hw|sim)
            vcd="${SCRIPT_DIR}/sim/sim/waves.vcd"
            if [[ ! -f "$vcd" ]]; then
                err "No waveform at ${vcd} — run Simulate first"
                return 1
            fi
            info "Opening ${vcd} ..."
            gtkwave "$vcd" &
            ;;
        sim_tap)
            local dir; dir="$(proj_dir)"
            echo
            echo -e " ${B}  Open waveform — sim_tap${R}"
            hr
            echo "  [1] tb_phy_bridge"
            echo "  [2] tb_smi_slave"
            echo "  [3] tb_top"
            echo "  [b] back"
            hr
            local sub
            ask "choice" sub
            case "$sub" in
                1) vcd="${dir}/sim/tb_phy_bridge.vcd" ;;
                2) vcd="${dir}/sim/tb_smi_slave.vcd" ;;
                3) vcd="${dir}/sim/tb_top.vcd" ;;
                b|B) return ;;
                *) err "Unknown option"; return ;;
            esac
            if [[ ! -f "$vcd" ]]; then
                err "No waveform at ${vcd} — run Simulate first"
                return 1
            fi
            info "Opening ${vcd} ..."
            gtkwave "$vcd" &
            ;;
    esac
}

# ── Monitor SPI ──────────────────────────────────────────────────────────────
do_monitor() {
    echo
    echo -e " ${B}  SPI Monitor${R}"
    hr
    echo -e "  source  ${PI_USER}@${PI_HOST} via ${SPI_DEV}"
    hr
    echo "  [1] Hex dump   — raw bytes to terminal"
    echo "  [2] Wireshark  — live Ethernet frame decode"
    echo "  [b] back"
    hr
    local sub
    ask "choice" sub
    [[ "$sub" == "b" || "$sub" == "B" ]] && return

    local rdir; rdir="$(remote_dir)"
    scp -q "$(proj_dir)/spi_read.py" "${PI_USER}@${PI_HOST}:${rdir}/spi_read.py" 2>/dev/null || true

    case "$sub" in
        1)
            info "Hex dump — Ctrl-C to stop"
            ssh -t "${PI_USER}@${PI_HOST}" "python3 ${rdir}/spi_read.py"
            ;;
        2)
            if ! command -v wireshark &>/dev/null; then
                err "wireshark not found — install with: sudo apt install wireshark"
                return 1
            fi
            local pcap_script="${SCRIPT_DIR}/spi2pcap.py"
            if [[ ! -f "$pcap_script" ]]; then
                err "spi2pcap.py not found at ${pcap_script}"
                return 1
            fi
            # dumpcap needs execute permission to read from the pipe interface.
            # Fix once with: sudo dpkg-reconfigure wireshark-common  (choose Yes)
            #                sudo usermod -aG wireshark $USER
            #                newgrp wireshark   (or re-login)
            if ! /usr/bin/dumpcap -h &>/dev/null 2>&1; then
                err "dumpcap permission denied — run these once to fix:"
                echo
                echo -e "  sudo dpkg-reconfigure wireshark-common   ${DIM}# choose Yes${R}"
                echo -e "  sudo usermod -aG wireshark \$USER"
                echo -e "  newgrp wireshark                          ${DIM}# or re-login${R}"
                echo
                return 1
            fi
            local fifo="/tmp/spi_ws_$$.pipe"
            rm -f "$fifo"
            mkfifo "$fifo"
            info "Live capture started — send traffic, close Wireshark to stop"
            # Capture pipeline writes pcap into the fifo
            ssh "${PI_USER}@${PI_HOST}" "python3 ${rdir}/spi_read.py --raw" \
                | python3 "$pcap_script" > "$fifo" &
            local cap_pid=$!
            # Wireshark reads the fifo as a live capture interface
            wireshark -k -i "$fifo" 2>/dev/null
            kill "$cap_pid" 2>/dev/null
            rm -f "$fifo"
            ok "Capture stopped"
            ;;
        *)
            err "Unknown option"
            ;;
    esac
}

# ── Switch project ────────────────────────────────────────────────────────────
do_switch_project() {
    echo
    echo -e " ${B}  Select project${R}"
    hr
    echo "  [1] hw       — iCE40HX8K-EVB hardware design (RMII + UART)"
    echo "  [2] sim      — basic top-level simulation"
    echo "  [3] sim_tap  — network tap simulation (phy_bridge, smi_slave)"
    echo "  [b] back"
    hr
    local sub
    ask "choice" sub
    case "$sub" in
        1) PROJECT="hw" ;;
        2) PROJECT="sim" ;;
        3) PROJECT="sim_tap" ;;
        b|B) return ;;
        *) err "Unknown option"; return ;;
    esac
    save
    ok "Switched to: ${PROJECT}"
}

# ── Test / Diagnose ───────────────────────────────────────────────────────────
do_test() {
    while true; do
        echo
        echo -e " ${B}  Test / Diagnose${R}"
        hr
        echo -e "  target   ${CYN}${PI_HOST}${R}"
        hr
        echo "  [1] Ping Pi              — 5× ICMP (IPv4 frames on tap)"
        echo "  [2] ARP ping             — 5× ARP broadcast (always tap-visible)"
        echo "  [3] Flood ping           — 200 packets @ 20 ms (stress traffic)"
        echo "  [4] Check SPI output     — sample 3 s of raw bytes from FPGA"
        echo "  [5] Link status on Pi    — ip link + addr (via SSH)"
        echo "  [6] TCP port check       — nc connect to a port on Pi"
        echo "  [b] back"
        hr
        local sub
        ask "choice" sub
        echo
        case "$sub" in
            1)
                info "Pinging ${PI_HOST} ..."
                ping -c 5 "$PI_HOST"
                ;;
            2)
                if command -v arping &>/dev/null; then
                    info "ARP ping → ${PI_HOST} ..."
                    arping -c 5 "$PI_HOST" 2>/dev/null \
                        || sudo arping -c 5 "$PI_HOST" 2>/dev/null \
                        || err "arping failed — try: sudo arping -c 5 ${PI_HOST}"
                else
                    err "arping not found — install: sudo apt install arping"
                fi
                ;;
            3)
                info "Flood ping → ${PI_HOST} (200 pkts, 20 ms interval) ..."
                ping -c 200 -i 0.02 "$PI_HOST" | tail -3
                ;;
            4)
                local rdir; rdir="$(remote_dir)"
                scp -q "$(proj_dir)/spi_read.py" \
                    "${PI_USER}@${PI_HOST}:${rdir}/spi_read.py" 2>/dev/null || true
                info "Sampling SPI for 3 s (non-0xFF = frame data) ..."
                ssh "${PI_USER}@${PI_HOST}" \
                    "timeout 3 python3 ${rdir}/spi_read.py 2>/dev/null" || true
                ;;
            5)
                info "Ethernet interfaces on ${PI_HOST} ..."
                remote "ip -c link show; echo; ip -4 addr show"
                ;;
            6)
                local port
                ask "TCP port to check [80]" port
                port="${port:-80}"
                info "Checking ${PI_HOST}:${port} ..."
                if nc -zw 2 "$PI_HOST" "$port" 2>/dev/null; then
                    ok "Port ${port} is open"
                else
                    err "Port ${port} is closed / unreachable"
                fi
                ;;
            b|B) return ;;
            *) err "Unknown option" ;;
        esac
        echo
        pause
    done
}

# ── Settings ──────────────────────────────────────────────────────────────────
do_settings() {
    while true; do
        clear
        echo -e " ${B}  Settings${R}"
        hr
        echo -e "  [1] Pi host    ${DIM}${PI_HOST}${R}"
        echo -e "  [2] Pi user    ${DIM}${PI_USER}${R}"
        echo -e "  [3] SPI device ${DIM}${SPI_DEV}${R}"
        echo -e "  [4] SPI speed  ${DIM}${SPI_SPEED} kHz${R}"
        echo -e "  [5] UART device${DIM} ${UART_DEV:-/dev/ttyAMA0}${R}"
        echo -e "  [6] UART baud  ${DIM}${UART_BAUD:-1000000}${R}"
        echo -e "  [7] CRESET pin ${DIM}GPIO ${CRESET_PIN}${R}"
        echo -e "  [8] CDONE pin  ${DIM}GPIO ${CDONE_PIN}${R}"
        echo "  [b] back"
        hr
        local sub v
        ask "choice" sub
        case "$sub" in
            1) ask "Pi host [${PI_HOST}]" v; [[ -n "$v" ]] && PI_HOST="$v"; save; ok "Saved" ;;
            2) ask "Pi user [${PI_USER}]" v; [[ -n "$v" ]] && PI_USER="$v"; save; ok "Saved" ;;
            3) ask "SPI device [${SPI_DEV}]" v; [[ -n "$v" ]] && SPI_DEV="$v"; save; ok "Saved" ;;
            4) ask "SPI speed kHz [${SPI_SPEED}]" v; [[ -n "$v" ]] && SPI_SPEED="$v"; save; ok "Saved" ;;
            5) ask "UART device [${UART_DEV:-/dev/ttyAMA0}]" v; [[ -n "$v" ]] && UART_DEV="$v"; save; ok "Saved" ;;
            6) ask "UART baud [${UART_BAUD:-1000000}]" v; [[ -n "$v" ]] && UART_BAUD="$v"; save; ok "Saved" ;;
            7) ask "CRESET GPIO pin [${CRESET_PIN}]" v; [[ -n "$v" ]] && CRESET_PIN="$v"; save; ok "Saved" ;;
            8) ask "CDONE GPIO pin [${CDONE_PIN}]" v; [[ -n "$v" ]] && CDONE_PIN="$v"; save; ok "Saved" ;;
            b|B) return ;;
            *) err "Unknown option" ;;
        esac
    done
}

# ── Main menu ─────────────────────────────────────────────────────────────────
main() {
    while true; do
        clear
        echo
        echo -e " ${B} ICE40 FPGA Tool${R}"
        hr
        echo -e "  project  ${CYN}${PROJECT}${R}"
        echo -e "  pi       ${PI_USER}@${PI_HOST}"
        echo -e "  spi      ${SPI_DEV} @ ${SPI_SPEED} kHz"
        hr
        echo "  [1] Build"
        echo "  [2] Upload"
        echo "  [3] Build + Upload"
        echo "  [4] Simulate"
        echo "  [5] Open waves"
        echo "  [6] Monitor SPI"
        echo "  [7] Test / Diagnose"
        echo "  [8] Switch project"
        echo "  [9] Settings"
        echo "  [q] Quit"
        hr
        echo
        local choice
        ask ">" choice
        echo
        case "$choice" in
            1) do_build ;;
            2) do_upload ;;
            3) do_build_upload ;;
            4) do_simulate ;;
            5) do_waves ;;
            6) do_monitor ;;
            7) do_test ;;
            8) do_switch_project ;;
            9) do_settings ;;
            q|Q) echo " bye"; exit 0 ;;
            *) err "Unknown option: ${choice}" ;;
        esac
        echo
        pause
    done
}

main
