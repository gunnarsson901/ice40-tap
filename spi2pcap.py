#!/usr/bin/env python3
"""
spi2pcap.py — Convert raw FPGA SPI Ethernet stream to pcap for Wireshark.

The FPGA streams Ethernet frames (dest-MAC … FCS) back-to-back, with
0xFF bytes filling the gaps between frames (FIFO-empty markers).
Frame boundaries are detected using the Ethernet FCS CRC32 residual:
  CRC32(valid_frame_including_FCS) == 0x2144DF1C
This requires no changes to the FPGA design.

Usage:
  # Live capture into Wireshark (Linux/Mac):
  ssh phoenix@192.168.0.107 "python3 ~/ICE/hw/spi_read.py --raw" \\
      | python3 spi2pcap.py | wireshark -k -i -

  # Save to file, then open:
  ssh phoenix@192.168.0.107 "python3 ~/ICE/hw/spi_read.py --raw" \\
      | python3 spi2pcap.py > capture.pcap
  wireshark capture.pcap

  # tshark (command-line) instead of Wireshark:
  ssh phoenix@192.168.0.107 "python3 ~/ICE/hw/spi_read.py --raw" \\
      | python3 spi2pcap.py | tshark -r -
"""

import sys
import struct
import zlib
import time

LINK_ETHERNET = 1
CRC_RESIDUAL  = 0x2144DF1C   # CRC32(valid Ethernet frame including FCS)
MIN_FRAME     = 64            # minimum Ethernet frame size (padded, with FCS)
MAX_FRAME     = 1518          # maximum standard Ethernet frame (1514 + 4 FCS)
READ_CHUNK    = 4096


def write_global_header(out):
    out.write(struct.pack('<IHHiIII',
        0xa1b2c3d4,    # magic number
        2, 4,          # pcap version 2.4
        0,             # UTC offset
        0,             # timestamp accuracy
        65535,         # snaplen
        LINK_ETHERNET, # DLT_EN10MB (standard Ethernet)
    ))
    out.flush()


def write_packet(out, frame: bytes, ts: float):
    # Wireshark DLT_EN10MB expects frames WITHOUT the trailing 4-byte FCS
    payload  = frame[:-4]
    ts_sec   = int(ts)
    ts_usec  = int((ts - ts_sec) * 1_000_000)
    n = len(payload)
    out.write(struct.pack('<IIII', ts_sec, ts_usec, n, n))
    out.write(payload)
    out.flush()


def find_frames(stream):
    """
    Generator: yield (timestamp, frame_bytes_including_fcs).

    Scans the raw byte stream for valid Ethernet frames by checking the
    CRC32 residual incrementally.  0xFF inter-frame padding is handled
    transparently; long 0xFF runs (>6) are fast-forwarded since at most
    6 consecutive 0xFF bytes appear in real data (broadcast dest MAC).
    """
    buf = bytearray()
    pos = 0
    t0  = time.monotonic()

    while True:
        chunk = stream.read(READ_CHUNK)
        if not chunk:
            return
        buf.extend(chunk)

        while pos + MIN_FRAME <= len(buf):
            # Fast-forward through long 0xFF padding runs.
            # A real Ethernet frame can start with up to 6 × 0xFF (broadcast
            # dest MAC), so leave 6 bytes before skipping.
            ff = 0
            while pos + ff < len(buf) and buf[pos + ff] == 0xFF:
                ff += 1
            if ff > 6:
                pos += ff - 6
                continue

            # Incrementally compute CRC32 from pos, extending one byte at a
            # time.  Stop as soon as the residual matches (frame found) or
            # we exceed MAX_FRAME (no frame starts at pos).
            max_end = min(pos + MAX_FRAME, len(buf))
            crc     = 0
            found   = False
            for end in range(pos + 1, max_end + 1):
                crc = zlib.crc32(buf[end - 1:end], crc)
                if end - pos >= MIN_FRAME and (crc & 0xFFFFFFFF) == CRC_RESIDUAL:
                    yield time.monotonic() - t0, bytes(buf[pos:end])
                    pos   = end
                    found = True
                    break

            if not found:
                pos += 1

        # Release consumed bytes so the buffer stays bounded
        if pos > 65536:
            buf = buf[pos:]
            pos = 0


def main():
    out = sys.stdout.buffer
    write_global_header(out)

    count      = 0
    last_print = time.monotonic()

    for ts, frame in find_frames(sys.stdin.buffer):
        write_packet(out, frame, ts)
        count += 1
        now = time.monotonic()
        if now - last_print >= 1.0:
            print(f'\r  {count} frames', file=sys.stderr, end='', flush=True)
            last_print = now


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        print('\n  stopped', file=sys.stderr)
