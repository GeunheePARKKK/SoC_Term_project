import argparse
import json
from pathlib import Path
from io import BytesIO
from zipfile import ZipFile
from hashlib import sha256

import numpy as np
from PIL import Image
import torch
from torch import nn
from torch.nn import functional as F

CLASSES = ("phone", "power_bank", "scissors", "wallet")
FOLDERS = ("phone", "powerbank", "scissors", "wallet")
SPECS = {
    "32_reference": (32, (12,20,28), False),
    "64_four_conv": (64, (12,20,28,32), False),
    "128_five_conv": (128, (12,20,28,32,32), False),
    "128_gap": (128, (12,20,28,32), True),
}


def load(path):
    frames, labels, names, split, groups = [], [], [], [], []
    seen = {}
    with ZipFile(path) as archive:
        for label, folder in enumerate(FOLDERS):
            prefix = f"captures/{folder}/"
            paths = sorted((n for n in archive.namelist() if n.startswith(prefix)
                            and n.endswith(".png") and "_x" not in Path(n).stem),
                           key=lambda n: int(Path(n).stem.rsplit("_", 1)[1]))
            if len(paths) < 60:
                raise ValueError(f"Expected at least 60 captures for {folder}")
            for i, name in enumerate(paths):
                group = i // 10
                # Two separated blocks per held-out split. Any short tail stays intact.
                partition = "test" if group in (2, 7) else "val" if group in (1, 5) else "train"
                with Image.open(BytesIO(archive.read(name))) as image:
                    if image.size != (128,128) or image.mode != "RGB":
                        raise ValueError(f"Expected 128x128 RGB: {name}")
                    rgb = np.array(image)
                digest = sha256(rgb.tobytes()).digest()
                if digest in seen and seen[digest] != (partition, label):
                    raise ValueError(f"Identical capture crosses partitions or labels: {name}")
                seen[digest] = partition, label
                frames.append(rgb)
                labels.append(label)
                names.append(name)
                split.append(partition)
                groups.append(f"{folder}/{group}")
    return np.stack(frames), torch.tensor(labels), names, np.array(split), groups


def inputs(frames, size):
    scale = 128 // size
    if scale != 1:
        sums = frames.reshape(-1,size,scale,size,scale,3).sum(axis=(2,4), dtype=np.uint32)
        frames = ((sums + scale**2//2) // scale**2).astype(np.uint8)
    return torch.from_numpy(frames).permute(0,3,1,2).contiguous().float() / 255


class Model(nn.Module):
    def __init__(self, size, channels, gap):
        super().__init__()
        self.convs = nn.ModuleList(nn.Conv2d(a,b,3,padding=1)
                                   for a,b in zip((3,*channels),channels))
        self.gap = gap
        self.fc = nn.Linear(channels[-1] * (1 if gap else (size >> len(channels))**2), len(CLASSES))

    def forward(self, x):
        for conv in self.convs:
            x = F.max_pool2d(F.relu(conv(x)), 2)
        return self.fc(x.mean(dim=(2,3)) if self.gap else x.flatten(1))


def evaluate(model, x, y):
    model.eval()
    with torch.inference_mode():
        logits = torch.cat([model(batch) for batch in x.split(16)])
    pred = logits.argmax(1)
    matrix = torch.bincount(y * 4 + pred, minlength=16).reshape(4,4)
    recall = (matrix.diag() / matrix.sum(1)).mean().item()
    return {"correct": int((pred == y).sum()), "n": len(y), "macro_recall": recall,
            "confusion": matrix.tolist()}, logits, pred


def train(spec, x, y, idx, val, epochs, seed):
    torch.manual_seed(seed)
    model = Model(*spec)
    optimizer = torch.optim.AdamW(model.parameters(), lr=.001, weight_decay=0)
    schedule = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=epochs)
    best = None
    for epoch in range(1,epochs+1):
        model.train()
        for selected in idx[torch.randperm(len(idx))].split(16):
            optimizer.zero_grad()
            F.cross_entropy(model(x[selected]), y[selected]).backward()
            optimizer.step()
        schedule.step()
        stats, scores, _ = evaluate(model,x[val],y[val])
        key = (stats["macro_recall"], -F.cross_entropy(scores,y[val]).item())
        if best is None or key > best[0]:
            best = key, epoch, {name: value.clone() for name,value in model.state_dict().items()}, stats
    return best


def export(model, path):
    with path.open("w", encoding="ascii") as f:
        f.write("#ifndef CNN_WEIGHTS_H\n#define CNN_WEIGHTS_H\n")
        layers = [(f"conv{i}",conv) for i,conv in enumerate(model.convs,1)]
        for name, layer in [*layers,("fc",model.fc)]:
            for suffix, tensor in (("weight",layer.weight),("bias",layer.bias)):
                values = tensor.detach().flatten().tolist()
                f.write(f"static const float {name}_{suffix}[{len(values)}] = {{\n")
                for start in range(0,len(values),6):
                    f.write("    "+", ".join(f"{v:.9e}f" for v in values[start:start+6])+",\n")
                f.write("};\n")
        f.write("#endif\n")


def main():
    p=argparse.ArgumentParser()
    p.add_argument("--captures",type=Path,required=True)
    p.add_argument("--out",type=Path,required=True)
    p.add_argument("--epochs",type=int,default=30)
    p.add_argument("--models",nargs="+",choices=SPECS,default=list(SPECS))
    args=p.parse_args()
    torch.set_num_threads(4)
    frames,y,names,split,groups=load(args.captures)
    args.out.mkdir(parents=True,exist_ok=True)
    idx,val,test=[torch.from_numpy(np.flatnonzero(split==part)) for part in ("train","val","test")]
    manifest=[{"name":n,"label":int(label),"group":g,"split":tag}
              for n,label,g,tag in zip(names,y,groups,split)]
    (args.out/"split.json").write_text(json.dumps(manifest,indent=2))
    print("split counts:", [y[ids].bincount(minlength=4).tolist() for ids in (idx,val,test)],flush=True)
    for name in args.models:
        spec=SPECS[name]
        x=inputs(frames,spec[0])
        runs=[]
        best=None
        for seed in (42,123):
            candidate=train(spec,x,y,idx,val,args.epochs,seed)
            key,epoch,state,stats=candidate
            runs.append({"seed":seed,"epoch":epoch,"validation":stats})
            if best is None or key>best[0]:
                best=key,epoch,state,stats,seed
            print(name,"seed",seed,"epoch",epoch,"validation",stats["macro_recall"],flush=True)
        _,epoch,state,validation,seed=best
        model=Model(*spec)
        model.load_state_dict(state)
        metrics, scores, pred=evaluate(model,x[test],y[test])
        folder=args.out/name
        folder.mkdir(exist_ok=True)
        torch.save(state,folder/"model.pt")
        export(model,folder/"cnn_weights.h")
        examples=[{"name":names[i],"label":int(y[i]),"predicted":int(b),"logits":a.tolist()}
                  for i,a,b in zip(test,scores,pred)]
        (folder/"test_vectors.json").write_text(json.dumps({"classes":CLASSES,"examples":examples},indent=2))
        side,channels,gap=spec
        macs=sum((side>>i)**2*9*a*b for i,(a,b) in enumerate(zip((3,*channels),channels)))
        macs+=model.fc.in_features*4
        report={"classes":CLASSES,"input_size":side,"channels":channels,"gap":gap,"macs":macs,
                "parameters":sum(p.numel() for p in model.parameters()),
                "method":"contiguous 10-frame blocks per class; val blocks 1 and 5, test blocks 2 and 7 (zero based); selection uses validation macro recall then loss",
                "counts":{part:y[ids].bincount(minlength=4).tolist() for part,ids in zip(("train","val","test"),(idx,val,test))},
                "runs":runs,"selected_seed":seed,"selected_epoch":epoch,"validation":validation,"test":metrics}
        (folder/"report.json").write_text(json.dumps(report,indent=2))
        print(name,"test",metrics,flush=True)


if __name__=="__main__":
    main()
