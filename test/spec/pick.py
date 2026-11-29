#!/usr/bin/env python3
"""Keep the heaviest simulation points of every workload, for a quick set
that tracks the full one: writes <out>/<benchmark>/<n>.simpoints and
<n>.weights with the kept weights scaled back to 1, and a copy of
<n>.intervals.

    pick.py [--top 1] [--cover 0] <profile dir> <out dir>

A workload keeps its --top heaviest points, and more until they reach
--cover of its weight.
"""
import argparse
import os


def read(path):
    """{cluster: value} of a SimPoint output, '<value> <cluster>' lines."""
    return {int(c): v for v, c in (line.split() for line in open(path))}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--top", type=int, default=1)
    ap.add_argument("--cover", type=float, default=0)
    ap.add_argument("prof")
    ap.add_argument("out")
    a = ap.parse_args()
    total = 0
    for b in sorted(os.listdir(a.prof)):
        if b == "log":
            continue
        for f in sorted(os.listdir(f"{a.prof}/{b}")):
            if not f.endswith(".simpoints"):
                continue
            n = f[:-len(".simpoints")]
            point = read(f"{a.prof}/{b}/{f}")
            weight = {c: float(w) for c, w in read(f"{a.prof}/{b}/{n}.weights").items()}
            kept, got = [], 0.0
            for c in sorted(weight, key=weight.get, reverse=True):
                if len(kept) >= a.top and got >= a.cover:
                    break
                kept.append(c)
                got += weight[c]
            intervals = int(open(f"{a.prof}/{b}/{n}.intervals").read())
            os.makedirs(f"{a.out}/{b}", exist_ok=True)
            with open(f"{a.out}/{b}/{n}.simpoints", "w") as sp, \
                    open(f"{a.out}/{b}/{n}.weights", "w") as wt:
                for c in kept:
                    sp.write(f"{point[c]} {c}\n")
                    wt.write(f"{weight[c] / got} {c}\n")
            with open(f"{a.out}/{b}/{n}.intervals", "w") as iv:
                iv.write(f"{intervals}\n")
            print(f"{b}/{n}: {len(kept)} points, {got:.3f} of the weight")
            total += len(kept)
    print(f"{total} points")


if __name__ == "__main__":
    main()
