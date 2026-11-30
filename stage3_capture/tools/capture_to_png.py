"""
Stage 3 PC tool: ask the board for camera frames over UART and save them as PNG.

Board side: stage3_capture/sdk_src/main.c
  'c' -> "FRAME <n> <w> <h>\\r\\n" + w*h*3 raw RGB bytes + "END\\r\\n"
  UART: 460800 bps 8N1

Examples
  py -3 tools\\capture_to_png.py --port COM23
        -> captures/frame_0000.png (128x128) + frame_0000_x4.png (512x512 preview)
  py -3 tools\\capture_to_png.py --port COM23 --label scissors -n 50 --interval 0.5
        -> captures/scissors/scissors_0000.png ... 50 frames
  py -3 tools\\capture_to_png.py --port COM23 --info
        -> print the IP status line and exit
"""
import argparse
import os
import sys
import time

import numpy as np
import serial
from PIL import Image


def read_line(ser, timeout_s):
    end = time.time() + timeout_s
    buf = b""
    while time.time() < end:
        ch = ser.read(1)
        if not ch:
            continue
        if ch == b"\n":
            return buf.decode("ascii", "replace").strip()
        buf += ch
    raise TimeoutError("no response from the board (is capture_app running? right COM port?)")


def read_exact(ser, n, timeout_s):
    end = time.time() + timeout_s
    data = bytearray()
    while len(data) < n:
        if time.time() > end:
            raise TimeoutError(f"frame data incomplete: {len(data)}/{n} bytes")
        chunk = ser.read(n - len(data))
        if chunk:
            data += chunk
    return bytes(data)


def grab(ser, timeout_s=3.0):
    ser.reset_input_buffer()
    ser.write(b"c")
    while True:
        line = read_line(ser, timeout_s)
        if line.startswith("ERR"):
            raise RuntimeError(line)
        if line.startswith("FRAME"):
            break
    parts = line.split()
    count, w, h = int(parts[1]), int(parts[2]), int(parts[3])
    raw = read_exact(ser, w * h * 3, timeout_s)
    tail = read_line(ser, timeout_s)
    if tail != "END":
        raise ValueError(f"expected END, got {tail!r}")
    img = np.frombuffer(raw, dtype=np.uint8).reshape(h, w, 3)
    return count, img


def grab_retry(ser, tries=3):
    """capture with automatic retry: a frame with missing bytes is discarded and re-captured"""
    last = None
    for t in range(tries):
        try:
            return grab(ser)
        except (TimeoutError, ValueError) as e:
            last = e
            print(f"   ! bad frame ({e}) -> retry {t + 1}/{tries}")
            time.sleep(0.3)                 # let the rest of the broken frame arrive
            ser.reset_input_buffer()
    raise RuntimeError(f"capture failed {tries} times: {last}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", required=True, help="UART COM port, e.g. COM23")
    ap.add_argument("--baud", type=int, default=460800)
    ap.add_argument("--out", default="captures", help="output folder")
    ap.add_argument("--label", default="", help="class name -> subfolder (e.g. scissors)")
    ap.add_argument("-n", "--count", type=int, default=1, help="number of frames")
    ap.add_argument("--interval", type=float, default=0.0, help="seconds between frames")
    ap.add_argument("--info", action="store_true", help="print IP status and exit")
    ap.add_argument("--no-preview", action="store_true", help="do not save the _x4 preview (dataset mode)")
    args = ap.parse_args()

    with serial.Serial(args.port, args.baud, timeout=0.2) as ser:
        try:
            ser.set_buffer_size(rx_size=1 << 20, tx_size=4096)   # Windows: big RX buffer (avoid drops)
        except Exception:
            pass
        if args.info:
            ser.reset_input_buffer()
            ser.write(b"i")
            print(read_line(ser, 3.0))
            return 0

        out_dir = os.path.join(args.out, args.label) if args.label else args.out
        os.makedirs(out_dir, exist_ok=True)
        prefix = args.label or "frame"
        # continue after the HIGHEST existing number (not the file count): if some photos were deleted,
        # counting files would restart inside the used range and overwrite existing photos
        used = [int(f[len(prefix) + 1:len(prefix) + 5]) for f in os.listdir(out_dir)
                if f.startswith(prefix + "_") and f.endswith(".png") and "_x" not in f
                and f[len(prefix) + 1:len(prefix) + 5].isdigit()]
        start_idx = max(used) + 1 if used else 0

        for k in range(args.count):
            t0 = time.time()
            n, img = grab_retry(ser)
            name = f"{prefix}_{start_idx + k:04d}"
            h, w = img.shape[:2]
            Image.fromarray(img).save(os.path.join(out_dir, name + ".png"))
            if not args.no_preview:
                Image.fromarray(img).resize((w * 4, h * 4), Image.NEAREST).save(os.path.join(out_dir, name + "_x4.png"))
            mean = img.reshape(-1, 3).mean(axis=0)
            print(f"[{k+1}/{args.count}] {name}.png {w}x{h}  ({time.time()-t0:.2f}s, capture #{n})  "
                  f"mean RGB = {mean[0]:.0f} {mean[1]:.0f} {mean[2]:.0f}")
            if args.interval > 0 and k + 1 < args.count:
                time.sleep(args.interval)
        print(f"saved to {os.path.abspath(out_dir)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
