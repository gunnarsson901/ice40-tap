#!/usr/bin/env python3
"""
spi_read.py — Read Ethernet frame bytes from FPGA over SPI.

The FPGA streams captured bytes MSB-first via the SPI flash lines.
0xFF = FIFO empty (no data). All other values are frame payload bytes.

Usage:
  python3 spi_read.py            # hex dump to stdout
  python3 spi_read.py --raw      # raw bytes to stdout (pipe to wireshark etc.)
"""
import spidev, sys, time, argparse

CHUNK    = 256          # bytes per SPI transaction
MAX_HZ   = 4_000_000   # 4 MHz — well within Pi SPI capability

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw',   action='store_true', help='write raw bytes to stdout')
    ap.add_argument('--speed', type=int, default=MAX_HZ, help='SPI clock Hz')
    args = ap.parse_args()

    spi = spidev.SpiDev()
    spi.open(0, 0)               # /dev/spidev0.0  (CE0 = GPIO8)
    spi.max_speed_hz = args.speed
    spi.mode = 0                 # CPOL=0, CPHA=0

    buf        = bytearray()
    total      = 0
    last_print = time.monotonic()

    try:
        while True:
            raw = bytes(spi.readbytes(CHUNK))

            if args.raw:
                # Pass every byte to stdout — 0xFF may appear in frame data
                # (e.g. broadcast dest MAC FF:FF:FF:FF:FF:FF).  Let the
                # downstream tool (spi2pcap.py) handle frame detection.
                total += len(raw)
                sys.stdout.buffer.write(raw)
                sys.stdout.buffer.flush()
            else:
                # Hex dump: strip 0xFF padding (FIFO-empty markers) for
                # readability.  Not suitable for piping to spi2pcap.py.
                payload = bytearray(b for b in raw if b != 0xFF)
                if payload:
                    total += len(payload)
                    for i in range(0, len(payload), 16):
                        chunk = payload[i:i+16]
                        hex_part = ' '.join(f'{b:02x}' for b in chunk)
                        asc_part = ''.join(chr(b) if 32 <= b < 127 else '.' for b in chunk)
                        print(f'{total - len(payload) + i:08x}  {hex_part:<47}  |{asc_part}|')

            # Print throughput every 5 s (hex-dump mode only)
            now = time.monotonic()
            if not args.raw and now - last_print >= 5.0:
                print(f'--- {total} bytes received ---', file=sys.stderr)
                last_print = now

    except KeyboardInterrupt:
        print(f'\n--- done: {total} bytes total ---', file=sys.stderr)
    finally:
        spi.close()

if __name__ == '__main__':
    main()
