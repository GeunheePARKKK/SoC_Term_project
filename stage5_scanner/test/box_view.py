"""
Box debugging view: what objdet sees and which box the ARM chose.

  py -3 stage5_scanner\\test\\box_view.py --port COM23 --name phone

Asks the board ('m') for the block map behind the current box and ('c') for a camera frame,
then saves stage5_scanner/test/views/<name>_<time>.png (480 x 272, the TFT layout, x2):
  - camera picture: only the centre 256 x 256 that the capture IP sends (the rest is gray)
  - red   = strong block  (brightness change > THRESH)
  - yellow = weak block   (texture rose > TEX)
  - green rectangle = the box the ARM computed
Close cnn_board.py first (only one program can open COM23).
"""
import argparse
import os
import sys
import time

import numpy as np
import serial
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
CROP_X, CROP_Y = 112, 8          # capture IP: centre 256x256 of the 480x272 camera frame, 2x2 averaged


def read_line(ser, timeout):
    end = time.time() + timeout
    buf = b""
    while time.time() < end:
        c = ser.read(1)
        if not c:
            continue
        if c == b"\n":
            return buf.decode("ascii", "replace").strip()
        buf += c
    raise TimeoutError(f"no line within {timeout}s")


def get_map(ser):
    ser.reset_input_buffer()
    ser.write(b"m")
    while not read_line(ser, 3.0).startswith("MAP"):
        pass
    rows = [read_line(ser, 2.0) for _ in range(34)]
    box = read_line(ser, 2.0).split()          # BOX found x0 x1 y0 y1 TEX t GROW g
    while read_line(ser, 2.0) != "END MAP":
        pass
    return rows, box


def get_frame(ser):
    ser.reset_input_buffer()
    ser.write(b"c")
    while True:
        line = read_line(ser, 3.0)
        if line.startswith("ERR"):
            raise RuntimeError(line)
        if line.startswith("FRAME"):
            break
    w, h = int(line.split()[2]), int(line.split()[3])
    data = bytearray()
    end = time.time() + 5
    while len(data) < w * h * 3 and time.time() < end:
        data += ser.read(w * h * 3 - len(data))
    read_line(ser, 2.0)                        # END
    return np.frombuffer(bytes(data), dtype=np.uint8).reshape(h, w, 3)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", required=True)
    ap.add_argument("--baud", type=int, default=460800)
    ap.add_argument("--name", default="view")
    args = ap.parse_args()
    with serial.Serial(args.port, args.baud, timeout=0.05) as ser:
        ser.set_buffer_size(rx_size=1 << 20)
        frame = get_frame(ser)
        rows, box = get_map(ser)

    canvas = Image.new("RGB", (480, 272), (60, 60, 60))
    canvas.paste(Image.fromarray(frame).resize((256, 256), Image.NEAREST), (CROP_X, CROP_Y))
    over = Image.new("RGBA", (480, 272), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    n_s = n_w = 0
    for by, row in enumerate(rows):
        for bx, ch in enumerate(row[:60]):
            r = (bx * 8, by * 8, bx * 8 + 7, by * 8 + 7)
            if ch == "S":
                d.rectangle(r, fill=(255, 0, 0, 110)); n_s += 1
            elif ch == "w":
                d.rectangle(r, fill=(255, 230, 0, 110)); n_w += 1
    img = Image.alpha_composite(canvas.convert("RGBA"), over).convert("RGB")
    d2 = ImageDraw.Draw(img)
    found, x0, x1, y0, y1 = int(box[1]), int(box[2]), int(box[3]), int(box[4]), int(box[5])
    if found:
        d2.rectangle((x0, y0, x1, y1), outline=(0, 255, 0), width=2)
    d2.rectangle((CROP_X, CROP_Y, CROP_X + 255, CROP_Y + 255), outline=(120, 120, 255))
    d2.text((4, 4), f"strong {n_s}  weak {n_w}  box {'x %d..%d y %d..%d' % (x0, x1, y0, y1) if found else 'none'}{' (texture fallback)' if found == 2 else ''}  "
                    f"{' '.join(box[6:])}", fill=(255, 255, 255))
    img = img.resize((960, 544), Image.NEAREST)
    os.makedirs(os.path.join(HERE, "views"), exist_ok=True)
    out = os.path.join(HERE, "views", f"{args.name}_{time.strftime('%H%M%S')}.png")
    img.save(out)
    print(f"strong {n_s}, weak {n_w}, box {box[1:6]}, {' '.join(box[6:])}")
    print("saved", out)


if __name__ == "__main__":
    sys.exit(main())
