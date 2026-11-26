#!/usr/bin/env python3
"""Build the bp_oracle trace image from a retire trace.

    test/gates/bp_trace.py [--test <name>] <log> <out.hex>

<log> is the output of a run with rvfi_tracer's TRACE_EN (plain text or a
`veryl test --format json` report, of which --test picks one test), e.g.
tb/test_core_oracle.veryl's test_orc_trace_<prog>. Every retired control-flow op becomes one 136-bit
record {v, taken, rvc, kind<3>, 2'b0, pc<64>, target<64>} in retire order;
kind is the core's CfiKind, taken is 1 for every jump and, for a
conditional branch, whether the next record starts elsewhere than pc + len.
"""

import json
import sys
from pathlib import Path

NONE, BR, JAL, JAL_CALL, JALR, JALR_CALL, JALR_RET, JALR_RETCALL = range(8)


def link(r):
    return r in (1, 5)


def cfi(w):
    op, rd, rs1 = w & 0x7F, (w >> 7) & 0x1F, (w >> 15) & 0x1F
    if op == 0x63:
        return BR
    if op == 0x6F:
        return JAL_CALL if link(rd) else JAL
    if op == 0x67 and (w >> 12) & 7 == 0:
        if link(rd) and link(rs1) and rd != rs1:
            return JALR_RETCALL
        if link(rd):
            return JALR_CALL
        if link(rs1):
            return JALR_RET
        return JALR
    return NONE


def lines(path, test):
    text = Path(path).read_text(errors="replace")
    try:
        tests = json.loads(text)["tests"]
        text = "\n".join(t.get("output", "") for t in tests if test is None or t["name"] == test)
    except (json.JSONDecodeError, KeyError, TypeError):
        pass
    return text.splitlines()


def main():
    args = sys.argv[1:]
    test = None
    if len(args) == 4 and args[0] == "--test":
        test, args = args[1], args[2:]
    if len(args) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    recs = []  # (kind, pc, insn field)
    for line in lines(args[0], test):
        t = line.split()
        if len(t) >= 5 and t[0] in ("R", "T"):
            recs.append((t[0], int(t[3], 16), t[4]))
    out = []
    for i, (k, pc, ins) in enumerate(recs[:-1]):
        if k != "R" or ins == "*":
            continue
        rvc = ins.endswith("c")
        kind = cfi(int(ins.rstrip("c"), 16))
        if kind == NONE:
            continue
        nxt = recs[i + 1][1]
        taken = kind != BR or nxt != pc + (2 if rvc else 4)
        v = (1 << 135) | (taken << 134) | (rvc << 133) | (kind << 130) | (pc << 64) | nxt
        out.append("%034x" % v)
    if not out:
        print("bp_trace: no records in %s" % args[0], file=sys.stderr)
        return 1
    Path(args[1]).parent.mkdir(parents=True, exist_ok=True)
    Path(args[1]).write_text("\n".join(out) + "\n")
    print("bp_trace: %d records from %d retired ops" % (len(out), len(recs)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
