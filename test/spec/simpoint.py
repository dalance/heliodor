#!/usr/bin/env python3
"""Choose simulation points from a basic-block vector file (SimPoint method).

Reads the QEMU bbv plugin output (one "T:bb:count :bb:count ..." line per
interval), normalizes each interval's vector, projects it to DIM random
dimensions, runs k-means for k = 1..MAXK and keeps the smallest k whose BIC
reaches THRESHOLD of the BIC range, as SimPoint 3.2 does. For each cluster it
prints the interval nearest the centroid and the cluster's share of the
instructions.

    simpoint.py <bbv> [--maxk 30] [--dim 15] [--seed 1] [--json out.json]
"""
import argparse
import json
import sys

import numpy as np


def read_bbv(path):
    rows = []
    for line in open(path):
        if not line.startswith("T"):
            continue
        row = {}
        for tok in line[1:].split():
            _, bb, cnt = tok.split(":")
            row[int(bb)] = int(cnt)
        rows.append(row)
    return rows


def to_matrix(rows):
    ids = sorted({bb for r in rows for bb in r})
    col = {bb: i for i, bb in enumerate(ids)}
    m = np.zeros((len(rows), len(ids)))
    for i, r in enumerate(rows):
        for bb, cnt in r.items():
            m[i, col[bb]] = cnt
    return m


def kmeans(x, k, rng, iters=100, starts=5):
    best = None
    for _ in range(starts):
        c = x[rng.choice(len(x), k, replace=False)]
        for _ in range(iters):
            d = ((x[:, None, :] - c[None, :, :]) ** 2).sum(-1)
            lab = d.argmin(1)
            nc = np.array([x[lab == j].mean(0) if (lab == j).any() else c[j] for j in range(k)])
            if np.allclose(nc, c):
                break
            c = nc
        d = ((x[:, None, :] - c[None, :, :]) ** 2).sum(-1)
        lab = d.argmin(1)
        sse = d[np.arange(len(x)), lab].sum()
        if best is None or sse < best[0]:
            best = (sse, c, lab)
    return best


def bic(x, c, lab, w):
    # The weighted BIC of SimPoint 3.2 (Pelleg and Moore's spherical Gaussian).
    n, dim = x.shape
    k = len(c)
    r = w.sum()
    sse = (w * ((x - c[lab]) ** 2).sum(1)).sum()
    var = max(sse / max(r - k, 1e-12), 1e-300) / dim
    ll = 0.0
    for j in range(k):
        rj = w[lab == j].sum()
        if rj <= 0:
            continue
        ll += (rj * np.log(rj) - rj * np.log(r) - rj * dim / 2 * np.log(2 * np.pi * var)
               - (w[lab == j] * ((x[lab == j] - c[j]) ** 2).sum(1)).sum() / (2 * var))
    p = (k - 1) + dim * k + 1
    return ll - p / 2 * np.log(r)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("bbv")
    ap.add_argument("--maxk", type=int, default=30)
    ap.add_argument("--dim", type=int, default=15)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--threshold", type=float, default=0.9)
    ap.add_argument("--json")
    a = ap.parse_args()

    m = to_matrix(read_bbv(a.bbv))
    ins = m.sum(1)
    x = m / ins[:, None]
    rng = np.random.default_rng(a.seed)
    x = x @ rng.uniform(-1, 1, (x.shape[1], a.dim))
    w = ins / ins.sum()

    fits = []
    for k in range(1, min(a.maxk, len(x)) + 1):
        _, c, lab = kmeans(x, k, rng)
        fits.append((k, c, lab, bic(x, c, lab, w)))
    lo = min(f[3] for f in fits)
    hi = max(f[3] for f in fits)
    k, c, lab, _ = next(f for f in fits if hi == lo or (f[3] - lo) / (hi - lo) >= a.threshold)

    points = []
    for j in range(k):
        idx = np.flatnonzero(lab == j)
        if len(idx) == 0:
            continue
        near = idx[((x[idx] - c[j]) ** 2).sum(1).argmin()]
        points.append({"interval": int(near), "weight": float(w[idx].sum())})
    points.sort(key=lambda p: p["interval"])

    out = {"intervals": len(x), "k": k, "points": points}
    for p in points:
        print(f"{p['interval']} {p['weight']:.6f}")
    if a.json:
        json.dump(out, open(a.json, "w"), indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
