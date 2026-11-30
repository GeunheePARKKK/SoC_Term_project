"""
128x128 CNN training on the new dataset (stage3_capture/captures_2), based on the teammate's
stage4_cnn/teammate_v3_ddr/train.py (same model, same split rule, same optimizer).

Changes from the teammate's script
  - reads the PNG folders directly (no zip), classes taken from the folder list (default: phone scissors wallet)
  - works for any number of classes (the teammate's version had 4 hard-coded)
  - prints progress every epoch
  - also writes the board files: sdk/cnn.c, sdk/cnn.h (class count + names), sdk/cnn_weights.h
  - optional --cap N: use at most N photos per class (wallet has 185, the others 100)
  - optional --bright A: random brightness x(1-A)..(1+A) and contrast per training image
  - optional --geo: random 90-degree rotation, horizontal flip and shift (up to --shift px) per training image
    (top-down camera: a rotated / flipped / moved object is still the same object)
  - at the end, classifies extra photos in live_check/<class>/*.png (live board frames not in the dataset)

Recipe (teammate v3, 128_five_conv): input 128x128 (no downsampling), conv 12/20/28/32/32 + ReLU + maxpool, FC,
  AdamW lr 1e-3, cosine LR, batch 16, best validation epoch kept, seeds 42 and 123 -> best by validation.
Split: per class, consecutive 10-photo groups; groups 2 and 7 -> test, 1 and 5 -> validation, rest -> train.

Run from the repo root:
  py -3 stage4_cnn\\train_128\\train_128.py
  py -3 stage4_cnn\\train_128\\train_128.py --epochs 30 --cap 100
Output: stage4_cnn\\train_128\\out\\  (written at the end of each model)
"""
import argparse
import json
import os
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
import torch
from PIL import Image
from torch import nn
from torch.nn import functional as F

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
SDK_TEMPLATE = REPO / "stage4_cnn" / "teammate_v3_ddr" / "128_five_conv" / "sdk"
NAME_OF = {"phone": "phone", "powerbank": "power_bank", "scissors": "scissors", "wallet": "wallet"}
SPECS = {
    "128_five_conv": (128, (12, 20, 28, 32, 32), False),
    "64_four_conv": (64, (12, 20, 28, 32), False),
}


def load(data_dir, folders, cap):
    frames, labels, names, split, groups = [], [], [], [], []
    seen = {}
    for label, folder in enumerate(folders):
        d = data_dir / folder
        paths = sorted((p for p in d.glob("*.png") if "_x" not in p.stem),
                       key=lambda p: int(p.stem.rsplit("_", 1)[1]))
        if cap:
            paths = paths[:cap]
        if len(paths) < 60:
            raise ValueError(f"need at least 60 photos for {folder}, found {len(paths)}")
        for i, path in enumerate(paths):
            group = i // 10
            partition = "test" if group in (2, 7) else "val" if group in (1, 5) else "train"
            with Image.open(path) as image:
                if image.size != (128, 128):
                    raise ValueError(f"expected 128x128: {path}")
                rgb = np.array(image.convert("RGB"))
            digest = sha256(rgb.tobytes()).digest()
            if digest in seen and seen[digest] != (partition, label):
                raise ValueError(f"identical photo in two partitions/labels: {path}")
            seen[digest] = partition, label
            frames.append(rgb)
            labels.append(label)
            names.append(f"{data_dir.name}/{folder}/{path.name}")
            split.append(partition)
            groups.append(f"{folder}/{group}")
    return np.stack(frames), torch.tensor(labels), names, np.array(split), groups


def side_of(spec):
    return spec[0]


def inputs(frames, size):
    scale = 128 // size
    if scale != 1:
        sums = frames.reshape(-1, size, scale, size, scale, 3).sum(axis=(2, 4), dtype=np.uint32)
        frames = ((sums + scale ** 2 // 2) // scale ** 2).astype(np.uint8)
    return torch.from_numpy(frames).permute(0, 3, 1, 2).contiguous().float() / 255


class Model(nn.Module):
    def __init__(self, size, channels, gap, n_cls):
        super().__init__()
        self.convs = nn.ModuleList(nn.Conv2d(a, b, 3, padding=1) for a, b in zip((3, *channels), channels))
        self.gap = gap
        self.fc = nn.Linear(channels[-1] * (1 if gap else (size >> len(channels)) ** 2), n_cls)

    def forward(self, x):
        for conv in self.convs:
            x = F.max_pool2d(F.relu(conv(x)), 2)
        return self.fc(x.mean(dim=(2, 3)) if self.gap else x.flatten(1))


def evaluate(model, x, y, n_cls):
    model.eval()
    with torch.inference_mode():
        logits = torch.cat([model(batch) for batch in x.split(16)])
    pred = logits.argmax(1)
    matrix = torch.bincount(y * n_cls + pred, minlength=n_cls * n_cls).reshape(n_cls, n_cls)
    recall = (matrix.diag() / matrix.sum(1).clamp(min=1)).mean().item()
    return {"correct": int((pred == y).sum()), "n": len(y), "macro_recall": recall,
            "confusion": matrix.tolist()}, logits, pred


def brightness_aug(xb, amount):
    """random per-image brightness (x0.7..1.3 for amount 0.3) and contrast (x0.8..1.2) -
    breaks the 'this class was shot in a brighter session' shortcut"""
    b = xb.shape[0]
    bright = torch.empty(b, 1, 1, 1).uniform_(1 - amount, 1 + amount)
    contrast = torch.empty(b, 1, 1, 1).uniform_(1 - amount * 2 / 3, 1 + amount * 2 / 3)
    mean = xb.mean(dim=(1, 2, 3), keepdim=True)
    return (((xb - mean) * contrast + mean) * bright).clamp(0, 1)


def geo_aug(xb, shift):
    """batched: random rot90 (k = 0..3), horizontal flip, and shift up to +-shift px (edges replicated)"""
    out = xb.clone()
    b = out.shape[0]
    ks = torch.randint(0, 4, (b,))
    for k in range(1, 4):
        m = ks == k
        if m.any():
            out[m] = torch.rot90(out[m], k, dims=(2, 3))
    m = torch.rand(b) < 0.5
    if m.any():
        out[m] = torch.flip(out[m], dims=(3,))
    if shift > 0:
        side = out.shape[-1]
        pad = F.pad(out, (shift, shift, shift, shift), mode="replicate")
        dx = torch.randint(-shift, shift + 1, (b,)).tolist()
        dy = torch.randint(-shift, shift + 1, (b,)).tolist()
        out = torch.stack([pad[i, :, shift + dy[i]:shift + dy[i] + side, shift + dx[i]:shift + dx[i] + side]
                           for i in range(b)])
    return out


def train(spec, n_cls, x, y, idx, val, epochs, seed, tag, t0, bright=0.0, geo=False, shift=12):
    torch.manual_seed(seed)
    model = Model(*spec, n_cls)
    optimizer = torch.optim.AdamW(model.parameters(), lr=.001, weight_decay=0)
    schedule = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=epochs)
    best = None
    for epoch in range(1, epochs + 1):
        model.train()
        tot, nb = 0.0, 0
        for selected in idx[torch.randperm(len(idx))].split(16):
            optimizer.zero_grad()
            xb = x[selected]
            if geo:
                xb = geo_aug(xb, shift)
            if bright > 0:
                xb = brightness_aug(xb, bright)
            loss = F.cross_entropy(model(xb), y[selected])
            loss.backward()
            optimizer.step()
            tot += loss.item(); nb += 1
        schedule.step()
        if val is None or len(val) == 0:        # --final: no validation, keep the last epoch
            best = (None, epoch, {n: v.clone() for n, v in model.state_dict().items()}, {})
            print(f"[{tag} seed {seed}] ep {epoch:2d}/{epochs}  loss {tot / nb:.3f}  ({time.time() - t0:.0f}s)",
                  flush=True)
            continue
        stats, scores, _ = evaluate(model, x[val], y[val], n_cls)
        key = (stats["macro_recall"], -F.cross_entropy(scores, y[val]).item())
        if best is None or key > best[0]:
            best = key, epoch, {n: v.clone() for n, v in model.state_dict().items()}, stats
        print(f"[{tag} seed {seed}] ep {epoch:2d}/{epochs}  loss {tot / nb:.3f}  "
              f"val {stats['correct']}/{stats['n']} (recall {stats['macro_recall']:.3f})  "
              f"best ep {best[1]}  ({time.time() - t0:.0f}s)", flush=True)
    return best


def export_weights(model, path):
    with path.open("w", encoding="ascii", newline="\n") as f:
        f.write("#ifndef CNN_WEIGHTS_H\n#define CNN_WEIGHTS_H\n")
        layers = [(f"conv{i}", conv) for i, conv in enumerate(model.convs, 1)]
        for name, layer in [*layers, ("fc", model.fc)]:
            for suffix, tensor in (("weight", layer.weight), ("bias", layer.bias)):
                values = tensor.detach().flatten().tolist()
                f.write(f"static const float {name}_{suffix}[{len(values)}] = {{\n")
                for start in range(0, len(values), 6):
                    f.write("    " + ", ".join(f"{v:.9e}f" for v in values[start:start + 6]) + ",\n")
                f.write("};\n")
        f.write("#endif\n")


def export_sdk(classes, sdk_dir, model):
    """teammate's 128_five_conv cnn.c / cnn.h with the class count and names changed"""
    sdk_dir.mkdir(parents=True, exist_ok=True)
    h = (SDK_TEMPLATE / "cnn.h").read_text()
    h = h.replace("#define CNN_CLASSES 4", f"#define CNN_CLASSES {len(classes)}")
    (sdk_dir / "cnn.h").write_text(h, newline="\n")
    c = (SDK_TEMPLATE / "cnn.c").read_text()
    old = '{ "phone", "power_bank", "scissors", "wallet" }'
    assert old in c
    c = c.replace(old, "{ " + ", ".join(f'"{n}"' for n in classes) + " }")
    (sdk_dir / "cnn.c").write_text(c, newline="\n")
    export_weights(model, sdk_dir / "cnn_weights.h")


def load_check(folder, classes, side):
    """extra photos <folder>/<class>/*.png -> (file, truth, tensor)"""
    items = []
    if folder and folder.is_dir():
        for cdir in sorted(d for d in folder.iterdir() if d.is_dir()):
            for f in sorted(cdir.glob("*.png")):
                a = np.array(Image.open(f).convert("RGB"))[None]
                items.append((f"{cdir.name}/{f.name}", NAME_OF.get(cdir.name, cdir.name), inputs(a, side)))
    return items


def run_cv(args, classes, frames, y, names, groups, t0):
    """K-fold over the 10-photo groups of every class: fold f -> test = groups g with g % K == f,
    validation = g % K == (f+1) % K, train = the rest. One seed (42) per fold to keep the time down."""
    K, n_cls = args.cv, len(classes)
    if K < 3:
        raise SystemExit("--cv needs at least 3 folds (one for test, one for validation, the rest for training)")
    gnum = np.array([int(g.rsplit("/", 1)[1]) for g in groups])
    name = args.models[0]
    spec = SPECS[name]
    x = inputs(frames, spec[0])
    check = load_check(args.check, classes, spec[0])
    folds = []
    for f in range(K):
        test_m = gnum % K == f
        val_m = gnum % K == (f + 1) % K
        idx = torch.from_numpy(np.flatnonzero(~test_m & ~val_m))
        val = torch.from_numpy(np.flatnonzero(val_m))
        test = torch.from_numpy(np.flatnonzero(test_m))
        _, epoch, state, _ = train(spec, n_cls, x, y, idx, val, args.epochs, 42, f"{name} fold {f + 1}/{K}", t0,
                                   args.bright, args.geo, args.shift)
        model = Model(*spec, n_cls)
        model.load_state_dict(state)
        metrics, _, pred = evaluate(model, x[test], y[test], n_cls)
        live_ok = 0
        for _, truth, t in check:
            with torch.inference_mode():
                live_ok += classes[int(model(t)[0].argmax())] == truth
        wrong = [names[i] for i, p_ in zip(test.tolist(), pred.tolist()) if p_ != int(y[i])]
        folds.append({"fold": f + 1, "epoch": epoch, "test": metrics, "live_ok": live_ok, "live_n": len(check),
                      "wrong": wrong})
        print(f"==> fold {f + 1}/{K}: TEST {metrics['correct']}/{metrics['n']}  live {live_ok}/{len(check)}  "
              f"best ep {epoch}", flush=True)

    acc = np.array([fd["test"]["correct"] / fd["test"]["n"] for fd in folds])
    conf = np.sum([np.array(fd["test"]["confusion"]) for fd in folds], axis=0)
    live = sum(fd["live_ok"] for fd in folds), sum(fd["live_n"] for fd in folds)
    print(f"\nCV {K}-fold  {name}  geo={args.geo} bright={args.bright} epochs={args.epochs}")
    print(f"   accuracy per fold: {[round(float(a) * 100, 1) for a in acc]}")
    print(f"   MEAN {acc.mean() * 100:.1f}%  (min {acc.min() * 100:.1f}%, max {acc.max() * 100:.1f}%)")
    for k, c in enumerate(classes):
        print(f"   {c:10s} {conf[k, k]}/{conf[k].sum()}   (row = {conf[k].tolist()})")
    print(f"   live check over all folds: {live[0]}/{live[1]}")
    report = {"cv": K, "model": name, "geo": args.geo, "bright": args.bright, "shift": args.shift if args.geo else 0,
              "epochs": args.epochs, "classes": classes, "fold_accuracy": acc.tolist(), "mean_accuracy": float(acc.mean()),
              "confusion_sum": conf.tolist(), "live_ok": live[0], "live_n": live[1], "folds": folds,
              "train_seconds": round(time.time() - t0)}
    (args.out / "cv_report.json").write_text(json.dumps(report, indent=1))
    print("saved:", args.out / "cv_report.json")


def run_final(args, classes, frames, y, names, t0):
    """board model: every photo is training data, fixed number of epochs, seed 42"""
    n_cls = len(classes)
    name = args.models[0]
    spec = SPECS[name]
    x = inputs(frames, spec[0])
    idx = torch.arange(len(y))
    counts = y.bincount(minlength=n_cls).tolist()
    print("FINAL model: classes", classes, " photos per class", counts, " epochs", args.epochs,
          " geo", args.geo, " bright", args.bright, flush=True)
    _, epoch, state, _ = train(spec, n_cls, x, y, idx, None, args.epochs, 42, f"{name} FINAL", t0,
                               args.bright, args.geo, args.shift)
    model = Model(*spec, n_cls)
    model.load_state_dict(state)
    folder = args.out
    if folder.exists():                       # never mix files of an older final model
        for f in folder.rglob("*"):
            if f.is_file():
                f.unlink()
    folder.mkdir(parents=True, exist_ok=True)
    torch.save(state, folder / "model.pt")
    export_sdk(classes, folder / "sdk", model)

    # sanity: accuracy on its own training photos (should be ~100%) and the live board photos
    train_stats, scores, pred = evaluate(model, x, y, n_cls)
    check = []
    for f, truth, t in load_check(args.check, classes, spec[0]):
        with torch.inference_mode():
            lg = model(t)[0]
        check.append({"file": f, "truth": truth, "pred": classes[int(lg.argmax())],
                      "logits": [round(float(v), 2) for v in lg]})
    # parity vectors for the board test: every 10th photo (NOT held out - only checks board == PC)
    sel = list(range(0, len(y), 10))
    examples = [{"name": names[i], "label": int(y[i]), "predicted": int(pred[i]), "logits": scores[i].tolist()}
                for i in sel]
    (folder / "test_vectors.json").write_text(json.dumps({"classes": classes, "examples": examples}, indent=1))
    report = {"final": True, "classes": classes, "folders": args.folders, "data": str(args.data),
              "photos_per_class": counts, "photos_total": int(len(y)), "epochs": args.epochs, "seed": 42,
              "geo": args.geo, "shift": args.shift if args.geo else 0, "bright": args.bright,
              "model": name, "parameters": sum(q.numel() for q in model.parameters()),
              "train_accuracy": train_stats, "extra_check": check, "train_seconds": round(time.time() - t0)}
    (folder / "report.json").write_text(json.dumps(report, indent=1))
    live_ok = sum(c["pred"] == c["truth"] for c in check)
    info = (f"FINAL board model  {time.strftime('%Y-%m-%d %H:%M')}\n"
            f"classes : {', '.join(classes)}\n"
            f"photos  : {', '.join(f'{c} {n}' for c, n in zip(classes, counts))}  (total {len(y)}, data {args.data.name})\n"
            f"recipe  : {name}, {args.epochs} epochs, geo={args.geo} shift={args.shift if args.geo else 0} "
            f"bright={args.bright}, seed 42, all photos used for training\n"
            f"check   : train {train_stats['correct']}/{train_stats['n']}, live photos {live_ok}/{len(check)}\n")
    (folder / "MODEL_INFO.txt").write_text(info)
    print("\n" + info, flush=True)
    for c in check:
        print(f"   {c['file']:28s} -> {c['pred']:9s} logits {c['logits']}", flush=True)
    print("saved:", folder, "  (board files in sdk/)", flush=True)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--data", type=Path, default=REPO / "stage3_capture" / "captures_2")
    p.add_argument("--folders", nargs="+", default=["phone", "scissors", "wallet"])
    p.add_argument("--out", type=Path, default=HERE / "out")
    p.add_argument("--epochs", type=int, default=30)
    p.add_argument("--cap", type=int, default=0, help="max photos per class (0 = all)")
    p.add_argument("--models", nargs="+", choices=SPECS, default=["128_five_conv"])
    p.add_argument("--bright", type=float, default=0.0,
                   help="brightness augmentation amount, e.g. 0.3 = x0.7..1.3 brightness (0 = off)")
    p.add_argument("--geo", action="store_true", help="random 90-degree rotation + flip + shift augmentation")
    p.add_argument("--shift", type=int, default=12, help="max shift in pixels for --geo (0 = no shift)")
    p.add_argument("--check", type=Path, default=HERE / "live_check",
                   help="folder of extra photos <class>/<*.png> (e.g. live board frames) to classify at the end")
    p.add_argument("--cv", type=int, default=0,
                   help="K-fold cross-validation over the 10-photo groups (e.g. 5). Only evaluates, exports nothing")
    p.add_argument("--final", action="store_true",
                   help="board model: train on ALL photos for exactly --epochs epochs (no validation/test), "
                        "always written to stage4_cnn/train_128/final/ (stage5 build_sw.tcl default)")
    args = p.parse_args()
    if args.final:
        args.out = HERE / "final"
    torch.set_num_threads(max(1, min(8, os.cpu_count() or 4)))
    t0 = time.time()

    classes = [NAME_OF.get(f, f) for f in args.folders]
    n_cls = len(classes)
    frames, y, names, split, groups = load(args.data, args.folders, args.cap)
    args.out.mkdir(parents=True, exist_ok=True)
    if args.cv:
        return run_cv(args, classes, frames, y, names, groups, t0)
    if args.final:
        return run_final(args, classes, frames, y, names, t0)
    idx, val, test = [torch.from_numpy(np.flatnonzero(split == part)) for part in ("train", "val", "test")]
    (args.out / "split.json").write_text(json.dumps(
        [{"name": n, "label": int(l), "group": g, "split": s} for n, l, g, s in zip(names, y, groups, split)], indent=1))
    counts = {part: y[ids].bincount(minlength=n_cls).tolist() for part, ids in zip(("train", "val", "test"), (idx, val, test))}
    print("classes:", classes, " counts per class:", counts, flush=True)

    for name in args.models:
        spec = SPECS[name]
        x = inputs(frames, spec[0])
        runs, best = [], None
        for seed in (42, 123):
            key, epoch, state, stats = train(spec, n_cls, x, y, idx, val, args.epochs, seed, name, t0,
                                             args.bright, args.geo, args.shift)
            runs.append({"seed": seed, "epoch": epoch, "validation": stats})
            if best is None or key > best[0]:
                best = key, epoch, state, stats, seed
        _, epoch, state, validation, seed = best
        model = Model(*spec, n_cls)
        model.load_state_dict(state)
        metrics, scores, pred = evaluate(model, x[test], y[test], n_cls)

        folder = args.out / name
        folder.mkdir(exist_ok=True)
        torch.save(state, folder / "model.pt")
        export_sdk(classes, folder / "sdk", model)
        examples = [{"name": names[i], "label": int(y[i]), "predicted": int(b), "logits": a.tolist()}
                    for i, a, b in zip(test.tolist(), scores, pred)]
        (folder / "test_vectors.json").write_text(json.dumps({"classes": classes, "examples": examples}, indent=1))
        side, channels, gap = spec
        # extra check on photos that are not in the dataset (e.g. live board frames)
        check = []
        if args.check and args.check.is_dir():
            for cdir in sorted(d for d in args.check.iterdir() if d.is_dir()):
                for f in sorted(cdir.glob("*.png")):
                    a = np.array(Image.open(f).convert("RGB"))[None]
                    with torch.inference_mode():
                        lg = model(inputs(a, side_of(spec)))[0]
                    pred = classes[int(lg.argmax())]
                    check.append({"file": f"{cdir.name}/{f.name}", "truth": cdir.name, "pred": pred,
                                  "logits": [round(float(v), 2) for v in lg]})
            if check:
                ok = sum(c["pred"] == NAME_OF.get(c["truth"], c["truth"]) for c in check)
                print(f"   extra check ({args.check.name}): {ok}/{len(check)} correct", flush=True)
                for c in check:
                    print(f"      {c['file']:28s} -> {c['pred']:9s} logits {c['logits']}", flush=True)

        report = {"classes": classes, "folders": args.folders, "data": str(args.data), "cap": args.cap,
                  "bright": args.bright, "geo": args.geo, "shift": args.shift if args.geo else 0,
                  "epochs": args.epochs, "extra_check": check,
                  "input_size": side, "channels": channels, "gap": gap,
                  "parameters": sum(q.numel() for q in model.parameters()),
                  "counts": counts, "runs": runs, "selected_seed": seed, "selected_epoch": epoch,
                  "validation": validation, "test": metrics, "train_seconds": round(time.time() - t0)}
        (folder / "report.json").write_text(json.dumps(report, indent=1))
        print(f"\n{name}: chosen seed {seed} epoch {epoch}  TEST {metrics['correct']}/{metrics['n']}  "
              f"macro recall {metrics['macro_recall']:.3f}", flush=True)
        for k, c in enumerate(classes):
            row = metrics["confusion"][k]
            print(f"   {c:10s} {row[k]}/{sum(row)}   (row = {row})", flush=True)
        print("saved:", folder, flush=True)


if __name__ == "__main__":
    main()
