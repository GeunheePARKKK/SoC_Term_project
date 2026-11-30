"""
Stage 4 PC tool for the board CNN (board side: stage4_cnn/board/sdk_src/main.c, UART 460800)

  test : send every test image of stage4_cnn/out/test_vectors.json to the board,
         compare the board logits with the PyTorch logits, report argmax agreement and time
           py -3 stage4_cnn\\board\\tools\\cnn_board.py --port COM23 test
  live : board captures from the camera and classifies; prints one line per frame (Ctrl+C stops)
           py -3 stage4_cnn\\board\\tools\\cnn_board.py --port COM23 live
"""
import argparse
import json
import os
import struct
import sys
import time

import numpy as np
import serial
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, "..", "..", ".."))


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
    raise TimeoutError(f"no line within {timeout}s (got {buf!r})")


def wait_for(ser, prefix, timeout):
    end = time.time() + timeout
    while time.time() < end:
        line = read_line(ser, max(0.1, end - time.time()))
        if line.startswith(prefix):
            return line
        if line.startswith("ERR"):
            raise RuntimeError(line)
    raise TimeoutError(f"no '{prefix}' line")


def run_test(ser, vectors, data_dir, tol):
    d = json.load(open(vectors))
    classes, ex = d["classes"], d["examples"]
    agree, max_err, times, wrong = 0, 0.0, [], []
    for i, e in enumerate(ex):
        img = np.array(Image.open(os.path.join(data_dir, e["name"])).convert("RGB"), dtype=np.uint8)
        assert img.shape == (128, 128, 3)
        ser.reset_input_buffer()
        ser.write(b"t")
        wait_for(ser, "READY", 3.0)
        ser.write(img.tobytes())
        line = wait_for(ser, "LOGITS", 10.0)
        parts = line.split()
        n = len(classes)
        board = [struct.unpack(">f", bytes.fromhex(h))[0] for h in parts[1:1 + n]]
        bmax = int(parts[parts.index("ARGMAX") + 1])
        us = int(parts[parts.index("US") + 1])
        err = max(abs(a - b) for a, b in zip(board, e["logits"]))
        pc_arg = int(np.argmax(e["logits"]))
        ok = bmax == pc_arg
        agree += ok
        max_err = max(max_err, err)
        times.append(us)
        if not ok:
            wrong.append(e["name"])
        print(f"[{i + 1:2d}/{len(ex)}] {e['name']:32s} board {classes[bmax]:10s} pc {classes[pc_arg]:10s} "
              f"label {classes[e['label']]:10s} max|err| {err:.2e}  {us / 1000:.2f} ms {'OK' if ok else 'MISMATCH'}",
              flush=True)
    print()
    print(f"argmax agree : {agree}/{len(ex)}")
    print(f"max |logit err| : {max_err:.2e}  ({'within' if max_err <= tol else 'ABOVE'} tolerance {tol:g})")
    print(f"downsample+CNN time : mean {np.mean(times) / 1000:.2f} ms, max {max(times) / 1000:.2f} ms (target 50 ms)")
    acc = sum(1 for e in ex if np.argmax(e["logits"]) == e["label"])
    print(f"accuracy vs labels (same as PC) : {acc}/{len(ex)}")
    if wrong:
        print("mismatches:", wrong)
    return 0 if agree == len(ex) else 1


def run_live(ser):
    ser.reset_input_buffer()
    ser.write(b"l")
    print("live: put an object under the camera (Ctrl+C to stop)")
    try:
        while True:
            line = read_line(ser, 10.0)
            if line:
                print(line, flush=True)
    except KeyboardInterrupt:
        pass
    finally:
        ser.write(b"x")
        time.sleep(0.3)
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("mode", choices=["test", "live"])
    ap.add_argument("--port", required=True)
    ap.add_argument("--baud", type=int, default=460800)
    ap.add_argument("--vectors", default=os.path.join(REPO, "stage4_cnn", "out", "test_vectors.json"))
    ap.add_argument("--data", default=os.path.join(REPO, "stage3_capture", "captures"))
    ap.add_argument("--tol", type=float, default=1e-3)
    args = ap.parse_args()
    with serial.Serial(args.port, args.baud, timeout=0.05) as ser:
        ser.set_buffer_size(rx_size=1 << 20, tx_size=1 << 17)
        time.sleep(0.1)
        if args.mode == "test":
            return run_test(ser, args.vectors, args.data, args.tol)
        return run_live(ser)


if __name__ == "__main__":
    sys.exit(main())
