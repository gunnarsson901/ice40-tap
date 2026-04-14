# ICE40 Network Tap

Passive Ethernet tap built on the iCE40HX8K-EVB FPGA. The FPGA captures frames from a LAN8720 PHY over RMII and forwards them to a Raspberry Pi Zero 2W via SMI (or UART in the simpler `hw` design).

## Hardware

| Board | Role |
|-------|------|
| Olimex iCE40HX8K-EVB (`hx8k`, `ct256`) | FPGA |
| LAN8720 breakout | 10/100 Ethernet PHY (RMII) |
| Raspberry Pi Zero 2W | Host — receives captured frames |

Programming: Pi SPI (`/dev/spidev0.0`) → `flashrom` → FPGA flash.

## Architecture

```
[Network] ──── RJ45 ──── LAN8720 ──── RMII ──── FPGA ──── SMI ──── Pi Zero 2W
                                                   │
                                               (tap copy)
```

## Pin Mapping

### Ethernet — RMII (LAN8720 ↔ FPGA)

| Function | Device Pin | Net (Verilog) | FPGA Pin (BGA) |
|----------|-----------|---------------|----------------|
| 50 MHz clock | nINT/RETCLK | `pio3_00` | **E4** (GBIN) |
| Data in 0 | RXD | `pio3_01` | **B2** |
| Data in 1 | RX1 | `pio3_08` | **G5** |
| Carrier sense | CRS | `pio3_07` | **D2** |
| TX enable | TX_EN | `pio3_02` | **F5** |
| Data out 0 | TXD | `pio3_09` | **D1** |
| Data out 1 | TX1 | `pio3_03` | **B1** |
| Management data | MDIO | `pio3_04` | **C1** |
| Management clock | MDC | `pio3_06` | **F4** |

### Pi Interface — SMI (FPGA ↔ Raspberry Pi GPIO)

| Function | Pi GPIO | Net (Verilog) | FPGA Pin (BGA) |
|----------|---------|---------------|----------------|
| SMI Data 0 | GPIO 8 | `pio3_15` | **F3** |
| SMI Data 1 | GPIO 9 | `pio3_16` | **H3** |
| SMI Data 2 | GPIO 10 | `pio3_17` | **F2** |
| SMI Data 3 | GPIO 11 | `pio3_18` | **H6** |
| SMI Data 4 | GPIO 12 | `pio3_19` | **F1** |
| SMI Data 5 | GPIO 13 | `pio3_20` | **H4** |
| SMI Data 6 | GPIO 14 | `pio3_21` | **G2** |
| SMI Data 7 | GPIO 15 | `pio3_22` | **J4** |
| SMI Address 0 | GPIO 0 | `pio3_23` | **G1** |
| SMI Address 1 | GPIO 1 | `pio3_24` | **J3** |
| SMI Read (SOE) | GPIO 18 | `pio3_25` | **G3** |
| SMI Write (SWE) | GPIO 19 | `pio3_26` | **K3** |

### SPI Flash

| Function | Net | FPGA Pin |
|----------|-----|----------|
| Flash MOSI | `spi_mosi` | **P11** |
| Flash MISO | `spi_miso` | **P12** |
| Flash SCK | `spi_sck` | **R11** |
| Config done | `spi_cdone` | **R11** |

### Board (iCE40HX8K-EVB onboard)

| Function | Net | FPGA Pin |
|----------|-----|----------|
| 100 MHz clock | `CLK` | **J3** |
| LED 1 | `LED1` | **M12** |
| LED 2 | `LED2` | **R16** |
| Button 1 | `BUT1` | **K11** |
| Button 2 | `BUT2` | **P13** |

### Pi Zero 2W — 40-pin GPIO Header

Physical connector layout, odd pins left / even pins right (pin 1 top-left).  
**Bold** FPGA ball = wired to FPGA in this project.

| Pin | BCM | Function | · | Function | BCM | Pin |
|----:|----:|:---------|:-:|:---------|----:|----:|
|  1 | —  | 3.3V PWR              | · | 5V PWR                            | —  |  2 |
|  3 |  2 | SDA1 (I2C)            | · | 5V PWR                            | —  |  4 |
|  5 |  3 | SCL1 (I2C)            | · | GND                               | —  |  6 |
|  7 |  4 | GPCLK0                | · | UART TXD / SMI Data 6 → **G2**    | 14 |  8 |
|  9 | —  | GND                   | · | UART RXD / SMI Data 7 → **J4**    | 15 | 10 |
| 11 | 17 | —                     | · | SMI Read SOE → **G3**             | 18 | 12 |
| 13 | 27 | —                     | · | GND                               | —  | 14 |
| 15 | 22 | —                     | · | —                                 | 23 | 16 |
| 17 | —  | 3.3V PWR              | · | —                                 | 24 | 18 |
| 19 | 10 | SPI0 MOSI / SMI D2 → **P11** | · | GND                      | —  | 20 |
| 21 |  9 | SPI0 MISO / SMI D1 → **P12** | · | —                        | 25 | 22 |
| 23 | 11 | SPI0 CLK  / SMI D3 → **R11** | · | SPI0 CE0 / SMI D0 → **R12** |  8 | 24 |
| 25 | —  | GND                   | · | SPI0 CE1                          |  7 | 26 |
| 27 |  0 | ID_SDA / SMI SA0 → **G1** | · | ID_SCL / SMI SA1 → **J3**    |  1 | 28 |
| 29 |  5 | —                     | · | GND                               | —  | 30 |
| 31 |  6 | —                     | · | SMI Data 4 → **F1**               | 12 | 32 |
| 33 | 13 | SMI Data 5 → **H4**   | · | GND                               | —  | 34 |
| 35 | 19 | SPI1 MISO / SMI Write SWE → **K3** | · | —                | 16 | 36 |
| 37 | 26 | —                     | · | SPI1 MOSI                         | 20 | 38 |
| 39 | —  | GND                   | · | SPI1 CLK                          | 21 | 40 |

> SPI0 pins (GPIO 8–11) serve double duty: `flashrom` uses them to program the FPGA flash, and at runtime `spi_slave.v` reuses the same lines to stream captured Ethernet bytes back to the Pi.  
> SMI pins (GPIO 0–1, 8–15, 18–19) are used by the `sim_tap` project for a higher-bandwidth interface.

## Project Layout

```
ICE/
├── hw/              # Hardware design — RMII rx → UART tx
│   ├── src/
│   │   ├── top.v
│   │   ├── rmii_rx.v
│   │   ├── sync_fifo.v
│   │   └── uart_tx.v
│   ├── top.pcf
│   └── Makefile
├── sim/             # Testbench for hw/
│   ├── src/top.v
│   ├── tb/tb_top.v
│   └── Makefile
├── sim_tap/         # Full tap simulation (phy_bridge + SMI slave)
│   ├── src/
│   ├── tb/
│   └── Makefile
├── docs/
│   └── iCE40LPHXFamilyDataSheet.pdf
└── ice.sh           # CLI workflow menu
```

## Workflow

Use the CLI menu:

```bash
./ice.sh
```

| Option | Action |
|--------|--------|
| `1` Build | rsync sources → Pi, run `make` (yosys → nextpnr → icepack) |
| `2` Upload | pad bitstream to 2 MB → `flashrom` over SPI |
| `3` Build + Upload | both in sequence |
| `4` Simulate | run iverilog locally; sim_tap has sub-menu |
| `5` Open waves | launch GTKWave with VCD |
| `6` Monitor UART | stream UART bytes as hex dump from Pi |
| `7` Switch project | `hw` / `sim` / `sim_tap` |
| `8` Settings | Pi host, SPI device, UART device, baud rate |

### Manual build

```bash
# On the Pi
cd ~/ICE/hw
make                          # synthesise + PnR + pack → build/top.bin

# Program flash from Pi
dd if=/dev/zero bs=2097152 count=1 of=/tmp/image.bin
dd if=build/top.bin of=/tmp/image.bin conv=notrunc
flashrom -p linux_spi:dev=/dev/spidev0.0,spispeed=1000 -w /tmp/image.bin
```

### Monitor UART output

```bash
# On the Pi — reads raw bytes from FPGA uart_tx pin (GPIO15 / ttyS0)
stty -F /dev/ttyS0 1000000 raw -echo cs8 -cstopb -parenb
cat /dev/ttyS0 | xxd
```

Generate traffic by plugging a cable into the LAN8720 RJ45 and pinging across it.

## Toolchain

| Tool | Used for |
|------|----------|
| `yosys` | Synthesis |
| `nextpnr-ice40` | Place and route |
| `icepack` | Bitstream packing |
| `flashrom` | Flash programming via Pi SPI |
| `iverilog` / `vvp` | Simulation |
| `gtkwave` | Waveform viewer |
