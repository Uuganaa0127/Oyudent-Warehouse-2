"""Small supervised invoice-to-variant matcher. No network, unpickling or disk output."""
import json
import os
import re
import sys

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["WANDB_MODE"] = "disabled"
import torch


def device():
    choices = []
    for i in range(torch.cuda.device_count()):
        name = torch.cuda.get_device_name(i)
        card = re.search(r"RTX\s+(\d\d)(\d\d)\b", name)
        if not card or int(card[1]) < 30 or int(card[2]) < 60:
            continue
        free, total = torch.cuda.mem_get_info(i)
        if total >= 5800 * 1024**2 and free >= 512 * 1024**2:
            choices.append((free, i))
    if not choices:
        raise RuntimeError("CUDA unavailable")
    return torch.device("cuda", max(choices)[1])


def train(data, gpu):
    # Only feature indices and anonymous catalog class indices enter this worker.
    features, labels = data["features"], data["labels"]
    n = len(labels)
    if not 1 <= n <= 256 or len(features) != n or set(labels) != set(range(max(labels)+1)):
        raise ValueError("Invalid training set")
    x = torch.zeros((n, 4096), dtype=torch.float32, device=gpu)
    for i, indices in enumerate(features):
        if not 1 <= len(indices) <= 1100 or not all(isinstance(v, int) and 0 <= v < 4096 for v in indices):
            raise ValueError("Invalid feature")
        x[i, indices] = 1.0
    x = torch.nn.functional.normalize(x)
    kernel = (x @ x.T).square()
    y = torch.eye(max(labels)+1, device=gpu)[labels, :]

    # Kernel ridge classification. Each training example stays on one side
    # of the split. Estimate only on held-out aliases of classes seen in train.
    def fit(k, targets):
        return torch.linalg.solve(k + 0.08*torch.eye(len(k),device=gpu), targets)

    train_ids, test_ids, seen = [], [], set()
    for i, label in enumerate(labels):
        if label in seen and len(test_ids) < n // 5:
            test_ids.append(i)
        else:
            seen.add(label)
            train_ids.append(i)
    correct, baseline = 0, 0
    if test_ids:
        part = kernel[train_ids][:, train_ids]
        out = kernel[test_ids][:, train_ids]
        truth = y[test_ids].argmax(1)
        pred = (out @ fit(part, y[train_ids])).argmax(1)
        nearest = y[train_ids][out.argmax(1)].argmax(1)
        correct = int((pred == truth).sum().item())
        baseline = int((nearest == truth).sum().item())
    coeff = fit(kernel, y)
    if not torch.isfinite(coeff).all():
        raise ValueError("Training failed")
    return {"weights":coeff.cpu().tolist(), "tested":len(test_ids), "correct":correct,
            "baseline":baseline, "gpu":torch.cuda.get_device_name(gpu)}


if __name__ == "__main__":
    try:
        gpu = device()
        if "--probe" in sys.argv:
            print(json.dumps({"gpu":torch.cuda.get_device_name(gpu)}))
        else:
            print(json.dumps(train(json.load(sys.stdin), gpu),allow_nan=False))
    except Exception:
        print(json.dumps({"error":"GPU training unavailable"}))
        sys.exit(1)

