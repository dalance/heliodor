#!/usr/bin/env python3
# Summarize a finished run into the JSON committed beside its platform:
#
#   synth/orfs/summary.py <stage dir>
#
# The stage is the one run.sh left (synth/orfs/<platform>/out/<target>), after
# finish or eco.sh. Writes synth/orfs/<platform>/results/<target>.json with the
# commits from revisions.log and the main figures of the final report. Times
# are in ns, lengths in um, areas in mm2, power in W and voltage in V.
import json
import pathlib
import re
import sys

# The time unit of each platform's libraries, in ns.
TIME_UNIT = {"ihp-sg13g2": 1.0, "asap7": 1e-3}

stage = pathlib.Path(sys.argv[1]).resolve()
target = stage.name
results = next((stage / "work" / "results").glob(f"*/heliodor_{target}/base"))
platform = results.parent.parent.name
logs = stage / "work" / "logs" / platform / f"heliodor_{target}" / "base"
reports = stage / "work" / "reports" / platform / f"heliodor_{target}" / "base"
ns = TIME_UNIT[platform]

m = json.loads((logs / "6_report.json").read_text())
route = json.loads((logs / "5_2_route.json").read_text())
f = lambda k: m[f"finish__{k}"]

sdc = (results / "6_final.sdc").read_text()
period = float(re.search(r"create_clock .*-period (\S+)", sdc).group(1)) * ns
with open(results / "6_final.def") as d:
    head = d.read(1 << 20)
dbu = int(re.search(r"UNITS DISTANCE MICRONS (\d+)", head).group(1))
x0, y0, x1, y1 = map(int, re.search(r"DIEAREA \( (-?\d+) (-?\d+) \) \( (-?\d+) (-?\d+) \)", head).groups())
drc = reports / "5_route_drc.rpt"
fmax = f("timing__fmax")
log = stage / "revisions.log"

summary = {
    "platform": platform,
    "target": target,
    "revisions": log.read_text().splitlines() if log.exists() else [],
    "clock": {
        "target_period_ns": round(period, 4),
        "min_period_ns": round(1e9 / fmax, 4),
        "fmax_mhz": round(fmax / 1e6, 2),
    },
    "timing": {
        "setup_ws_ns": round(f("timing__setup__ws") * ns, 4),
        "setup_tns_ns": round(f("timing__setup__tns") * ns, 4),
        "hold_ws_ns": round(f("timing__hold__ws") * ns, 4),
        "setup_violations": f("timing__drv__setup_violation_count"),
        "hold_violations": f("timing__drv__hold_violation_count"),
        "max_slew_violations": f("timing__drv__max_slew"),
        "max_cap_violations": f("timing__drv__max_cap"),
        "max_fanout_violations": f("timing__drv__max_fanout"),
    },
    "area": {
        "die_um": [(x1 - x0) / dbu, (y1 - y0) / dbu],
        "die_mm2": round(f("design__die__area") / 1e6, 4),
        "core_mm2": round(f("design__core__area") / 1e6, 4),
        "stdcell_mm2": round(f("design__instance__area__stdcell") / 1e6, 4),
        "macro_mm2": round(f("design__instance__area__macros") / 1e6, 4),
        "stdcells": f("design__instance__count__stdcell"),
        "macros": f("design__instance__count__macros"),
        "utilization": round(f("design__instance__utilization"), 4),
    },
    "power_w": {
        "total": f("power__total"),
        "internal": f("power__internal__total"),
        "switching": f("power__switching__total"),
        "leakage": f("power__leakage__total"),
    },
    "ir_drop_worst_v": f("design_powergrid__drop__worst__net:VDD__corner:default"),
    "routing": {
        "wirelength_um": route["detailedroute__route__wirelength"],
        "vias": route["detailedroute__route__vias"],
        "drc_violations": drc.read_text().count("violation type:") if drc.exists() else None,
    },
}

out = pathlib.Path(__file__).resolve().parent / platform / "results" / f"{target}.json"
out.parent.mkdir(exist_ok=True)
out.write_text(json.dumps(summary, indent=2) + "\n")
print(out)
