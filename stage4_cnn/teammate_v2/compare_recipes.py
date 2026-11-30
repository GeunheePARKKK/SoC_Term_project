"""Compare board-compatible training recipes on two blocked validation folds."""
import argparse
from dataclasses import asdict, dataclass, replace
from hashlib import sha256
from io import BytesIO
import json
import math
from pathlib import Path
from statistics import mean
from zipfile import ZipFile

import numpy as np
from PIL import Image
import torch
from torch import nn
from torch.nn import functional as F

from reference_trainer import Net, confusion, downsample_like_board, export_weights_h, macro_recall, to_tensor

CLASSES = ("phone", "power_bank", "scissors", "wallet")
FOLDERS = ("phone", "powerbank", "scissors", "wallet")
GAP = 3


@dataclass(frozen=True)
class Recipe:
    name: str
    channels: tuple = (8, 16, 24)
    lr: float = 0.001
    decay: float = 0.0
    smoothing: float = 0.0
    balanced: bool = False
    shift: int = 0
    degrees: int = 0


BASE = Recipe("baseline")
RECIPES = (
    BASE,
    replace(BASE, name="lower_lr", lr=0.0005),
    replace(BASE, name="weight_decay", decay=0.02),
    replace(BASE, name="label_smoothing", smoothing=0.08),
    replace(BASE, name="class_weights", balanced=True),
    replace(BASE, name="translate", shift=2),
    replace(BASE, name="rotate_translate", shift=2, degrees=15),
    replace(BASE, name="width_12_20_28", channels=(12, 20, 28)),
    replace(BASE, name="width_12_24_32", channels=(12, 24, 32)),
    replace(BASE, name="width_16_24_32", channels=(16, 24, 32)),
)


def load_captures(path):
    groups, removed = [], []
    seen = {}
    with ZipFile(path) as archive:
        for label, folder in enumerate(FOLDERS):
            prefix = f"captures/{folder}/"
            files = [n for n in archive.namelist() if n.startswith(prefix)
                     and Path(n).suffix.lower() == ".png" and "_x" not in Path(n).stem]
            files.sort(key=lambda n: int(Path(n).stem.rsplit("_", 1)[1]))
            if len(files) < 30:
                raise ValueError(f"Too few captures in {folder}")
            group = []
            for name in files:
                with Image.open(BytesIO(archive.read(name))) as image:
                    if image.mode != "RGB" or image.size != (128, 128):
                        raise ValueError(f"Expected 128x128 RGB: {name}")
                    pixels = downsample_like_board(np.asarray(image))
                digest = sha256(pixels.tobytes()).digest()
                if digest in seen:
                    previous, other_label = seen[digest]
                    if other_label != label:
                        raise ValueError(f"Identical model inputs have conflicting labels: {previous}, {name}")
                    removed.append(name)
                    continue
                seen[digest] = name, label
                group.append((pixels, label, name))
            groups.append(group)
    return groups, removed


def partitions(groups):
    development, test, gaps = [], [], []
    for group in groups:
        cut = len(group) - round(len(group) * 0.15)
        development.append(group[:cut-GAP])
        gaps.extend(group[cut-GAP:cut])
        test.extend(group[cut:])
    folds = []
    for location in (0.30, 0.65):
        training, validation = [], []
        for group in development:
            start = round(len(group) * location)
            stop = start + round(len(group) * 0.16)
            training.extend(group[:start-GAP] + group[stop+GAP:])
            validation.extend(group[start:stop])
        folds.append((training, validation))
    return development, test, gaps, folds


def model_for(recipe):
    a, b, c = recipe.channels
    model = Net(n_cls=len(CLASSES))
    if recipe.channels != BASE.channels:
        model.c1 = nn.Conv2d(3, a, 3, padding=1)
        model.c2 = nn.Conv2d(a, b, 3, padding=1)
        model.c3 = nn.Conv2d(b, c, 3, padding=1)
        model.fc = nn.Linear(c * 16, len(CLASSES))
    return model


def augment(images, recipe, generator):
    n = len(images)
    angle = (torch.rand(n, generator=generator) * 2 - 1) * math.radians(recipe.degrees)
    shift = (torch.rand((n, 2), generator=generator) * 2 - 1) * (recipe.shift / 16)
    c, s = angle.cos(), angle.sin()
    matrices = torch.stack((c, -s, shift[:, 0], s, c, shift[:, 1]), dim=1)
    grid = F.affine_grid(matrices.reshape(-1, 2, 3), images.shape, align_corners=False)
    return F.grid_sample(images, grid, padding_mode="border", align_corners=False)


def fit(recipe, training, validation, epochs, horizon, seed):
    torch.manual_seed(seed)
    generator = torch.Generator().manual_seed(seed)
    model = model_for(recipe)
    optimizer = torch.optim.AdamW(model.parameters(), lr=recipe.lr, weight_decay=recipe.decay)
    schedule = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=horizon)
    x, y = training
    weights = y.bincount().float().reciprocal() if recipe.balanced else None
    loss_fn = nn.CrossEntropyLoss(weight=weights, label_smoothing=recipe.smoothing)
    best = None
    for epoch in range(1, epochs + 1):
        model.train()
        for idx in torch.randperm(len(y)).split(32):
            batch = x[idx]
            if recipe.shift or recipe.degrees:
                batch = augment(batch, recipe, generator)
            optimizer.zero_grad()
            loss_fn(model(batch), y[idx]).backward()
            optimizer.step()
        schedule.step()
        if validation is not None:
            model.eval()
            vx, vy = validation
            with torch.inference_mode():
                logits = model(vx)
            recall = macro_recall(logits.argmax(1), vy, len(CLASSES))
            loss = F.cross_entropy(logits, vy).item()
            key = (recall, -loss)
            if best is None or key > best[0]:
                best = key, epoch
    return model.eval(), best


def evaluate(model, test):
    x, labels = to_tensor(test)
    with torch.inference_mode():
        logits = model(x)
    pred = logits.argmax(1)
    return {
        "correct": int((pred == labels).sum()), "n": len(labels),
        "macro_recall": macro_recall(pred, labels, len(CLASSES)),
        "confusion": confusion(pred, labels, len(CLASSES)),
    }, logits.tolist(), pred.tolist()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--captures", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--epochs", type=int, default=55)
    args = parser.parse_args()
    torch.set_num_threads(2)
    groups, duplicates = load_captures(args.captures)
    development, test, gaps, folds = partitions(groups)
    fold_tensors = [(to_tensor(train), to_tensor(val)) for train, val in folds]
    rankings = []
    for recipe in RECIPES:
        metrics = []
        for index, (train, val) in enumerate(fold_tensors):
            _, ((recall, neg_loss), epoch) = fit(
                recipe, train, val, args.epochs, args.epochs, 42 + index)
            metrics.append({"macro_recall": recall, "loss": -neg_loss, "epoch": epoch})
        values = [item["macro_recall"] for item in metrics]
        result = {"recipe": asdict(recipe), "folds": metrics, "mean": mean(values), "worst": min(values)}
        rankings.append(result)
        print(recipe.name, [round(v, 4) for v in values], flush=True)
    rankings.sort(key=lambda run: (run["mean"], run["worst"],
                                   -mean(m["loss"] for m in run["folds"])), reverse=True)
    selected = rankings[0]
    baseline = next(row for row in rankings if row["recipe"]["name"] == BASE.name)
    training = to_tensor([item for group in development for item in group])
    args.out.mkdir(parents=True, exist_ok=True)
    report = {"classes": CLASSES, "captures_per_class_after_dedup": [len(g) for g in groups],
              "duplicate_model_inputs_removed": duplicates,
              "development_count": len(training[1]), "test_gap_count": len(gaps),
              "fold_sizes": [[len(train), len(val)] for train, val in folds],
              "ranking": rankings, "selected": selected["recipe"]["name"], "finals": {}}
    for tag, row in (("baseline", baseline), ("selected", selected)):
        recipe = next(r for r in RECIPES if r.name == row["recipe"]["name"])
        epoch = max(1, round(mean(m["epoch"] for m in row["folds"])))
        model, _ = fit(recipe, training, None, epoch, args.epochs, 42)
        metrics, logits, predictions = evaluate(model, test)
        metrics.update(recipe=asdict(recipe), epoch=epoch,
                       parameters=sum(param.numel() for param in model.parameters()))
        report["finals"][tag] = metrics
        print(tag, metrics, flush=True)
        folder = args.out / tag
        folder.mkdir(exist_ok=True)
        torch.save(model.state_dict(), folder / "model.pt")
        export_weights_h(model, folder / "cnn_weights.h")
        examples = [{"name": name, "label": label, "predicted": pred, "logits": logit}
                    for (_, label, name), pred, logit in zip(test, predictions, logits)]
        (folder / "test_vectors.json").write_text(json.dumps(
            {"classes": CLASSES, "examples": examples}, indent=2), encoding="utf8")
    report["split"] = {
        "development": [item[2] for group in development for item in group],
        "test": [item[2] for item in test], "test_gap": [item[2] for item in gaps],
        "fold_validation": [[item[2] for item in val] for _, val in folds],
    }
    (args.out / "report.json").write_text(json.dumps(report, indent=2), encoding="utf8")


if __name__ == "__main__":
    main()
