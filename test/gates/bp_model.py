#!/usr/bin/env python3
"""Trace-driven TAGE model: compare direction-history schemes on CoreMark.

    test/gates/bp_model.py <coremark.orc.hex> <coremark10.orc.hex> [<name filter> ...]

The images are bp_trace.py output for the 1- and 10-iteration CoreMark runs.
Prints the steady-state conditional mispredicts per kilo-instruction (the
difference of the two runs over 9 iterations of 329,214 instructions) per
predictor configuration and training delay (in branches), split into the
straddling taken branches no direction predictor can fix and the rest.
"""
import sys
from collections import deque

BR = 1


def load(path):
    recs = []
    for ln in open(path):
        v = int(ln, 16)
        if not (v >> 135) & 1:
            continue
        taken = (v >> 134) & 1
        rvc = (v >> 133) & 1
        kind = (v >> 130) & 7
        pc = (v >> 64) & ((1 << 64) - 1)
        tgt = v & ((1 << 64) - 1)
        recs.append((kind, pc, tgt, taken, rvc))
    return recs


def fold(h, length, w):
    h &= (1 << length) - 1
    r = 0
    while h:
        r ^= h & ((1 << w) - 1)
        h >>= w
    return r


class Tage:
    def __init__(s, lens, idx_w=10, tag_w=9, base_w=12, u_w=1, hist="path", shift=2, delay=0, fbytes=16):
        s.lens, s.idx_w, s.tag_w, s.u_w = lens, idx_w, tag_w, u_w
        s.base = [2] * (1 << base_w)
        s.base_w = base_w
        s.n = len(lens)
        s.tab = [dict() for _ in lens]  # idx -> [tag, ctr, u]
        s.hist, s.shift = hist, shift
        s.h = 0
        s.hl = max(lens) if lens else 1
        s.q = deque()
        s.delay = delay
        s.fb = fbytes
        s.lfsr = 0xACE1
        s.uamax = (1 << u_w) - 1

    def key(s, pc):
        # per-branch index: the hardware's per-slot sub-entries come close to it
        return pc >> 1

    def hashes(s, pc, h):
        k = s.key(pc)
        out = []
        for i, L in enumerate(s.lens):
            idx = (k ^ (k >> s.idx_w) ^ fold(h, L, s.idx_w) ^ (i * 0x55)) & ((1 << s.idx_w) - 1)
            tag = (k ^ (k >> 7) ^ fold(h, L, s.tag_w) ^ (fold(h, L, s.tag_w - 1) << 1)) & ((1 << s.tag_w) - 1)
            out.append((idx, tag))
        return out

    def predict(s, pc):
        hs = s.hashes(pc, s.h)
        bidx = (pc >> 1) & ((1 << s.base_w) - 1)
        prov = -1
        alt = -1
        for i in range(s.n - 1, -1, -1):
            e = s.tab[i].get(hs[i][0])
            if e and e[0] == hs[i][1]:
                if prov < 0:
                    prov = i
                elif alt < 0:
                    alt = i
                    break
        basep = s.base[bidx] >= 2
        if prov >= 0:
            pe = s.tab[prov][hs[prov][0]]
            ppred = pe[1] >= 4
            if alt >= 0:
                apred = s.tab[alt][hs[alt][0]][1] >= 4
            else:
                apred = basep
            weak = pe[1] in (3, 4) and pe[2] == 0
            pred = apred if weak else ppred
        else:
            ppred = apred = basep
            pred = basep
        umask = []
        for i in range(s.n):
            e = s.tab[i].get(hs[i][0])
            umask.append(e is None or e[2] == 0)
        return pred, (hs, bidx, prov, alt, ppred, apred, pred, umask)

    def train(s, meta, taken):
        hs, bidx, prov, alt, ppred, apred, pred, umask = meta
        c = s.base[bidx]
        s.base[bidx] = min(3, c + 1) if taken else max(0, c - 1)
        if prov >= 0:
            e = s.tab[prov].get(hs[prov][0])
            if e and e[0] == hs[prov][1]:
                e[1] = min(7, e[1] + 1) if taken else max(0, e[1] - 1)
                if ppred != apred:
                    e[2] = min(s.uamax, e[2] + 1) if ppred == taken else max(0, e[2] - 1)
        if pred != taken and prov < s.n - 1:
            cands = [i for i in range(prov + 1, s.n) if umask[i]]
            if cands:
                s.lfsr = ((s.lfsr >> 1) ^ (-(s.lfsr & 1) & 0xB400)) & 0xFFFF
                pick = cands[0]
                if len(cands) > 1 and (s.lfsr & 1):
                    pick = cands[1]
                s.tab[pick][hs[pick][0]] = [hs[pick][1], 4 if taken else 3, 0]
            else:
                for i in range(prov + 1, s.n):
                    e = s.tab[i].get(hs[i][0])
                    if e:
                        e[2] = max(0, e[2] - 1)

    def push_hist(s, kind, pc, tgt, taken):
        m = (1 << s.hl) - 1
        if s.hist == "path":
            if taken:
                fp = ((pc >> 1) ^ (tgt >> 2)) & 0xFF
                s.h = ((s.h << s.shift) ^ fp) & m
        elif s.hist == "ghist":
            if kind == BR:
                s.h = ((s.h << 1) | taken) & m
        elif s.hist == "gpath":
            if kind == BR:
                s.h = ((s.h << 1) | taken) & m
            elif taken:
                s.h = ((s.h << 1) | ((pc >> 2) & 1)) & m

    def run(s, recs):
        mis = 0
        nbr = 0
        strad = 0
        for kind, pc, tgt, taken, rvc in recs:
            if kind == BR:
                nbr += 1
                st = (not rvc) and (pc % s.fb) == s.fb - 2
                pred, meta = s.predict(pc)
                if st:
                    if taken:
                        strad += 1
                        mis += 1
                elif pred != taken:
                    mis += 1
                s.q.append((meta, taken))
                while len(s.q) > s.delay:
                    m, t = s.q.popleft()
                    s.train(m, t)
            s.push_hist(kind, pc, tgt, taken)
        return mis, strad, nbr


def main():
    cm1 = load(sys.argv[1])
    cm10 = load(sys.argv[2])
    INS = 329214 * 9
    cfgs = [
        ("bimodal", dict(lens=[])),
        ("ghist 4T 8/16/32/64", dict(lens=[8, 16, 32, 64], hist="ghist")),
        ("ghist 4T 6/12/24/48", dict(lens=[6, 12, 24, 48], hist="ghist")),
        ("path s2 4T 8/16/32/64", dict(lens=[8, 16, 32, 64], hist="path", shift=2)),
        ("path s2 4T 16/32/64/128", dict(lens=[16, 32, 64, 128], hist="path", shift=2)),
        ("path s1 4T 8/16/32/64", dict(lens=[8, 16, 32, 64], hist="path", shift=1)),
        ("path s2 6T 8..128", dict(lens=[8, 12, 20, 36, 64, 128], hist="path", shift=2)),
    ]
    extra = sys.argv[3:]
    for d in [0, 16]:
        for name, kw in cfgs:
            if extra and not any(x in name for x in extra):
                continue
            a = Tage(delay=d, **kw).run(cm1)
            b = Tage(delay=d, **kw).run(cm10)
            mis = b[0] - a[0]
            st = b[1] - a[1]
            print("delay %2d %-28s cond MPKI %.2f (straddle %.2f, rest %.2f)" % (d, name, mis * 1000 / INS, st * 1000 / INS, (mis - st) * 1000 / INS), flush=True)


main()
