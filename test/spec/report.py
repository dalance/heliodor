#!/usr/bin/env python3
"""Weighted CPI of the SPEC checkpoint runs, from `veryl test --format json`
reports: a workload's CPI is the weighted CPI of its points, and a
benchmark's is that of its workloads weighted by their lengths.

    report.py [--tag T] [--base old.json]... <points dir> <new.json ...>

The points dir is a profile dir (simpoints.sh) or a pick.py output. With
--base, prints the IPC change of each benchmark against the base runs.
"""
import argparse
import json
import math
import os
import re

CINT = {"400", "401", "403", "429", "445", "456", "458", "462", "464", "471",
        "473", "483"}


def results(paths):
    """{test name: CPI} of the passed SPEC runs."""
    out = {}
    for p in paths:
        for t in json.load(open(p))["tests"]:
            m = re.search(r"spec: cycles=\s*(\d+) urecs=\s*(\d+)", t.get("output", ""))
            if t["status"] == "pass" and m and int(m.group(2)):
                out[t["name"]] = int(m.group(1)) / int(m.group(2))
    return out


def pairs(path):
    return [(int(a), int(b)) for a, b in (line.split() for line in open(path))]


def intervals(d, n):
    return int(open(f"{d}/{n}.intervals").read())


def cpis(pts, cpi, tag):
    """{benchmark: CPI}, leaving out benchmarks with a point missing."""
    out = {}
    for b in sorted(os.listdir(pts)):
        if b == "log" or not os.path.isdir(f"{pts}/{b}"):
            continue
        tot = num = 0.0
        missing = []
        for f in sorted(os.listdir(f"{pts}/{b}")):
            if not f.endswith(".simpoints"):
                continue
            n = f[:-len(".simpoints")]
            interval = dict((c, i) for i, c in pairs(f"{pts}/{b}/{f}"))
            w_cpi = 0.0
            for line in open(f"{pts}/{b}/{n}.weights"):
                w, c = line.split()
                name = "test_spec_" + re.sub(r"\W", "_", f"{b}_{n}_{interval[int(c)]}{tag}").lower()
                if name not in cpi:
                    missing.append(name)
                    continue
                w_cpi += float(w) * cpi[name]
            size = intervals(f"{pts}/{b}", n)
            tot += size
            num += size * w_cpi
        if missing:
            print(f"{b}: {len(missing)} points missing, e.g. {missing[0]}")
        elif tot:
            out[b] = num / tot
    return out


def geomean(xs):
    return math.exp(sum(map(math.log, xs)) / len(xs)) if xs else float("nan")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tag", default="")
    ap.add_argument("--base", action="append", default=[])
    ap.add_argument("pts")
    ap.add_argument("new", nargs="+")
    a = ap.parse_args()
    new = cpis(a.pts, results(a.new), a.tag)
    base = cpis(a.pts, results(a.base), a.tag) if a.base else {}
    print(f"{'benchmark':16} {'CPI':>7} {'IPC':>7}" + (f" {'base IPC':>9} {'change':>8}" if base else ""))
    for b, c in new.items():
        line = f"{b:16} {c:7.3f} {1 / c:7.3f}"
        if b in base:
            line += f" {1 / base[b]:9.3f} {base[b] / c - 1:+8.2%}"
        print(line)
    for suite, pick in (("CINT", lambda b: b[:3] in CINT), ("CFP", lambda b: b[:3] not in CINT),
                        ("all", lambda b: True)):
        bs = [b for b in new if pick(b)]
        if not bs:
            continue
        line = f"{suite + ' geomean':16} {'':7} {geomean([1 / new[b] for b in bs]):7.3f}"
        both = [b for b in bs if b in base]
        if both:
            g0 = geomean([1 / base[b] for b in both])
            g1 = geomean([1 / new[b] for b in both])
            line += f" {g0:9.3f} {g1 / g0 - 1:+8.2%}"
        print(line + f"  ({len(bs)} benchmarks)")


if __name__ == "__main__":
    main()
