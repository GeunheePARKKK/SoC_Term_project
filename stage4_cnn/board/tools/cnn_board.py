"""
Stage 4 PC tool for the board CNN (board side: stage4_cnn/board/sdk_src/main.c, UART 460800)

  test : send every test image of stage4_cnn/out/test_vectors.json to the board,
         compare the board logits with the PyTorch logits, report argmax agreement and time
           py -3 stage4_cnn\\board\\tools\\cnn_board.py --port COM23 test
  live : board captures from the camera and classifies; prints one line per frame (Ctrl+C stops)
           py -3 stage4_cnn\\board\\tools\\cnn_board.py --port COM23 live
         --alarm : play tools\\sounds\\alarm.wav on the laptop when "scissors" is predicted
                   continuously for 2 s (once per detection; --danger / --hold / --rearm to change)
           py -3 stage4_cnn\\board\\tools\\cnn_board.py --port COM23 live --alarm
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
    vec_root = os.path.dirname(os.path.dirname(os.path.abspath(vectors)))   # <model>/test/test_vectors.json -> <model>
    for i, e in enumerate(ex):
        rgb_file = os.path.join(vec_root, e["rgb"]) if "rgb" in e else None
        if rgb_file and os.path.isfile(rgb_file):     # the package's own raw 128x128 RGB input
            img = np.frombuffer(open(rgb_file, "rb").read(), dtype=np.uint8).reshape(128, 128, 3)
        else:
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


class Alarm:
    """Plays the alarm WAV when the same danger class is predicted continuously for `hold` seconds.
    Plays once per detection; re-arms after that class has been gone for `rearm` seconds."""

    def __init__(self, wav, classes, hold, rearm):
        self.wav, self.classes, self.hold, self.rearm = wav, set(classes), hold, rearm
        self.since = None        # time the current run of danger predictions started
        self.last_seen = 0.0     # last time a danger class was predicted
        self.fired = False
        self.ok = False
        try:
            import winsound
            self.winsound = winsound
            self.ok = os.path.isfile(wav)
        except ImportError:
            self.winsound = None
        if not self.ok:
            print(f"[alarm] WAV not found or not on Windows: {wav}  -> alarm disabled", flush=True)

    def update(self, cls):
        now = time.time()
        if cls in self.classes:
            self.last_seen = now
            if self.since is None:
                self.since = now
            if not self.fired and now - self.since >= self.hold:
                self.fired = True
                print(f"*** ALARM: {cls} for {self.hold:.1f} s ***", flush=True)
                if self.ok:   # async: keeps reading UART while the sound plays
                    self.winsound.PlaySound(self.wav, self.winsound.SND_FILENAME | self.winsound.SND_ASYNC)
        else:
            self.since = None    # the run of danger predictions is broken
            if self.fired and now - self.last_seen >= self.rearm:
                self.fired = False


def forward_keys(ser):
    """type a board key and press Enter (e.g. b, ], [, ., ,) - sent while live output keeps running"""
    import threading

    def loop():
        for text in sys.stdin:
            for ch in text.strip():
                ser.write(ch.encode("ascii", "ignore"))
                time.sleep(0.05)

    threading.Thread(target=loop, daemon=True).start()


def run_live(ser, alarm=None):
    ser.reset_input_buffer()
    ser.write(b"l")
    print("live: put an object under the camera (Ctrl+C to stop)")
    print("      type a board key + Enter to send it: b = relearn background, [ / ] texture -/+, , / . grow -/+")
    forward_keys(ser)
    try:
        while True:
            line = read_line(ser, 10.0)
            if line:
                print(line, flush=True)
                if alarm and line.startswith("PRED "):
                    alarm.update(line.split()[1])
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
    ap.add_argument("--alarm", action="store_true",
                    help="live: play the alarm sound when a danger class is seen continuously for --hold seconds")
    ap.add_argument("--alarm-wav", default=os.path.join(HERE, "sounds", "alarm.wav"))
    ap.add_argument("--danger", nargs="+", default=["scissors"], help="class names that trigger the alarm")
    ap.add_argument("--hold", type=float, default=2.0, help="seconds of continuous danger before the alarm")
    ap.add_argument("--rearm", type=float, default=1.0, help="seconds without danger before it can fire again")
    args = ap.parse_args()
    with serial.Serial(args.port, args.baud, timeout=0.05) as ser:
        ser.set_buffer_size(rx_size=1 << 20, tx_size=1 << 17)
        time.sleep(0.1)
        if args.mode == "test":
            return run_test(ser, args.vectors, args.data, args.tol)
        alarm = Alarm(args.alarm_wav, args.danger, args.hold, args.rearm) if args.alarm else None
        return run_live(ser, alarm)


if __name__ == "__main__":
    sys.exit(main())
