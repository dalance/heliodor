#!/usr/bin/env python3
"""CPI stack and mispredict breakdown of bench runs.

    test/gates/perf_report.py [--pair <short>:<long>:<n>] <log> [<log> ...]

Each log is a `veryl test --format json` report (or plain text) of runs on
tb/arch_soc_harness.veryl, which prints `arch: ... cycles=<c> instret=<i>`
and the perf_acc counters (PERF/PB lines, see test/gates/fire_check.py) per
test. For every test the script prints cycles, instret, IPC, the CPI stack
(core_types::CpiPerf: one class per cycle, so the classes sum to the
cycles) and the mispredicts per kilo-instruction.

--pair a:b:n takes the steady state of n more iterations from the tests
named a (fewer iterations) and b (n more): every count is the difference
b - a divided by n. For CoreMark (`--pair
test_cbench_w2_coremark:test_cbench_w2_coremark10:9`) it also prints
CoreMark/MHz = 1e6 / (cycles per iteration).
"""

import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import fire_check as fc  # noqa: E402

CPI = ["base", "fe_mis", "fe_pdr", "fe_flush", "fe_ic", "fe_tlb", "fe_other", "ld_mem", "ld_other", "st", "long",
       "exec", "cm_st", "cm_other"]
LDW = ["iq_fence", "iq_sel", "pipe", "ready", "pk_fill", "pk_busy", "pk_sq", "pk_head", "pk_xlate", "done",
       "other"]
MIS = [("cm.mispred", "all retired"), ("cm.mis_br", "conditional"), ("front.btb.cold", "  of which no BTB slot"),
       ("cm.mis_jal", "JAL (straddling)"), ("cm.mis_jalr", "indirect JALR"), ("cm.mis_ret", "return"),
       ("front.pdr.V5", "predecode: JAL not in BTB"), ("front.pdr.V3", "predecode: wrong direct target"),
       ("front.pdr.V1", "predecode: exit not on a start"), ("front.pdr.V2", "predecode: exit not a CFI"),
       ("front.pdr.V4", "predecode: straddling exit"), ("front.carry", "straddling exits predicted (not a miss)"),
       ("front.carry_nop", "  carry blocks with nothing to carry"), ("front.dir.mis", "trained blocks with a wrong direction"),
       ("front.dir.alloc", "  of which allocated a TAGE entry"), ("front.dir.afail", "  of which found none free")]


def tests_of(path):
    """(name, output) per test of a log."""
    text = Path(path).read_text(errors="replace")
    try:
        d = json.loads(text)
        return [(t["name"], t.get("output", "")) for t in d.get("tests", [])]
    except json.JSONDecodeError:
        return [(Path(path).stem, text)]


def parse(output, structs, enums, consts):
    m = re.search(r"arch: tohost=\S+ cycles=\s*(\d+) instret=\s*(\d+)", output)
    if not m:
        return None
    r = {"cycles": int(m.group(1)), "instret": int(m.group(2))}
    hdr, bits = None, {}
    for line in output.splitlines():
        t = line.split()
        if len(t) == 9 and t[0] == "PERF" and int(t[1]) >= 2:
            hdr = [int(x) for x in t[1:]]
        elif len(t) == 4 and t[0] == "PB" and int(t[1]) >= 2:
            bits[int(t[2])] = int(t[3])
    if hdr is None:
        return r
    _, _, width, n_iq, iw, mw, wbn, rcw = hdr
    syms = dict(consts, N_IQ=n_iq, ISSUE_W=iw, MEM_W=mw, WB_N=wbn, RETIRE_CNT_W=rcw)
    lay = fc.Layout(structs, enums, syms)
    leaves = []
    lay.leaves("CorePerf", "", 0, leaves)
    for lsb, w, name in leaves:
        if w == 1:
            r[name] = bits.get(lsb, 0)
    return r


def report(name, r, per=None):
    c, n = r["cycles"], r["instret"]
    print("== %s%s" % (name, " (per iteration)" if per else ""))
    print("cycles %.0f  instret %.0f  IPC %.3f" % (c, n, n / c if c else 0))
    if per == "coremark":
        print("CoreMark/MHz %.2f" % (1e6 / c))
    if "cpi.base" in r:
        tot = sum(r.get("cpi." + k, 0) for k in CPI)
        print("CPI stack (cycles, %% of cycles, CPI); classes sum to %.0f" % tot)
        for k in CPI:
            v = r.get("cpi." + k, 0)
            print("  %-9s %12.0f %6.2f%% %7.4f" % (k, v, 100.0 * v / c if c else 0, v / n if n else 0))
        print("ld_other by where the head load is (cycles, % of cycles)")
        for k in LDW:
            v = r.get("ldw." + k, 0)
            print("  %-9s %12.0f %6.2f%%" % (k, v, 100.0 * v / c if c else 0))
        print("mispredicts (count, MPKI)")
        for k, label in MIS:
            v = r.get(k, 0)
            print("  %-32s %10.0f %7.2f" % (label, v, 1000.0 * v / n if n else 0))
    print()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pair", action="append", default=[], metavar="short:long:n")
    ap.add_argument("logs", nargs="+")
    a = ap.parse_args()

    structs, enums, consts = fc.parse_sources()
    runs = {}
    for path in a.logs:
        for name, out in tests_of(path):
            r = parse(out, structs, enums, consts)
            if r is not None:
                runs[name] = r
    if not runs:
        print("perf_report: no runs in the logs", file=sys.stderr)
        return 2
    for name in sorted(runs):
        report(name, runs[name])
    for spec in a.pair:
        s, l, k = spec.split(":")
        if s not in runs or l not in runs:
            print("perf_report: pair %s: missing run" % spec, file=sys.stderr)
            return 2
        d = {key: (runs[l].get(key, 0) - runs[s].get(key, 0)) / float(k) for key in runs[l]}
        report("%s - %s" % (l, s), d, per="coremark" if "coremark" in s else "iter")
    return 0


if __name__ == "__main__":
    sys.exit(main())
