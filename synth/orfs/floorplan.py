# Draw the floorplan of a finished run from the dump of floorplan.tcl:
#   python3 synth/orfs/floorplan.py <dump> book/src/img <images.json>
# Each tile takes the color of the unit with the most cell area in it, at an
# opacity that follows the cell density. The palette is the one of the book's
# block diagrams (book/diagrams.py).
import json, re, sys

DUMP, OUT = sys.argv[1], sys.argv[2]
CONF = json.load(open(sys.argv[3]))

C = {
    "front": "#4a7fc1",
    "ren": "#5a9a4a",
    "exe": "#8a5cc1",
    "mem": "#c19a2e",
    "cm": "#d4813a",
    "vu": "#7b8794",
}
UNITS = [
    ("front", r"u_(ic|ifu|bpu|ftq|ext|itlb|iptw)"),
    ("ren", r"u_(rq|dec|ren|fl_int|fl_fp|dp)"),
    ("exe", r"g_iq.*|g_rs.*|g_ep.*|u_prf_.*|u_bt"),
    ("mem", r"g_mp.*|u_(lq|sq|sb|dc|dtlb|dptw|at|io|arb|dxarb|islot|xctx)"),
    ("cm", r"u_(rob|commit|trap|csr|flush.*|trig)"),
    ("vu", r"u_(vu|vrf|vua|vum)"),
]
MACROS = [
    ("ic", r"/u_ic/"),
    ("btb", r"/u_bpu/u_btb/"),
    ("dir", r"/u_bpu/u_dir/"),
    ("dc", r"/u_dc/"),
    ("itlb", r"/u_iptw/"),
    ("dtlb", r"/u_dptw/"),
]
L = {
    "en": dict(front="Front end", ren="Decode · rename · dispatch", exe="Schedule · execute",
               mem="Load / store · memory", cm="Commit", vu="Vector unit", sram="SRAM macro",
               ic="I-cache", btb="BTB", dir="Direction predictor", dc="D-cache data",
               itlb="I-STLB", dtlb="D-STLB"),
    "ja": dict(front="フロントエンド", ren="デコード · リネーム · ディスパッチ", exe="スケジュール · 実行",
               mem="ロード / ストア · メモリ", cm="コミット", vu="ベクトルユニット", sram="SRAM マクロ",
               ic="I-cache", btb="BTB", dir="方向予測器", dc="D-cache データ",
               itlb="I-STLB", dtlb="D-STLB"),
}

STYLE = """<style>
text{font-family:-apple-system,"Segoe UI","Hiragino Sans","Noto Sans CJK JP",Meiryo,Helvetica,Arial,sans-serif;fill:#1f2933;font-size:13px}
.m{font-weight:600}
.h{stroke:#fff;stroke-width:4px;stroke-linejoin:round}
</style>"""

macros, cells = [], {}
for line in open(DUMP):
    f = line.split()
    if f[0] == "die":
        x0, y0, x1, y1, dbu, tile = map(int, f[1:])
    elif f[0] == "macro":
        macros.append((f[1].replace("\\", ""), *map(int, f[2:6])))
    else:
        tx, ty, u, a = int(f[1]), int(f[2]), f[3].replace("\\", ""), int(f[4])
        k = next((c for c, p in UNITS if re.fullmatch(p, u)), None)
        if k is None:
            continue
        t = cells.setdefault((tx, ty), {})
        t[k] = t.get(k, 0) + a

# Four pixels to a tile, so that the tiles meet on whole pixels.
S = 4 / tile
PAD, LEG = 20, 290
DIE = (x1 - x0) * S


def px(x):
    return PAD + (x - x0) * S


def py(y):
    return PAD + DIE - (y - y0) * S


def rect(x, y, w, h, extra):
    return f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" {extra}/>'


def draw(t):
    b = rect(px(x0), py(y1), (x1 - x0) * S, (y1 - y0) * S, 'fill="#fff" stroke="#3e4c59" stroke-width="1.4"')
    # Tiles merged into runs along x of one color and opacity, one path each.
    runs, paths = {}, {}
    for (tx, ty), a in cells.items():
        k = max(a, key=a.get)
        op = min(4, 1 + int(4 * sum(a.values()) / (tile * tile) / 0.35))
        runs.setdefault(ty, []).append((tx, k, op))
    w = tile * S
    for ty, r in runs.items():
        r.sort()
        i = 0
        while i < len(r):
            j = i
            while j + 1 < len(r) and r[j + 1][0] == r[j][0] + 1 and r[j + 1][1:] == r[i][1:]:
                j += 1
            tx, k, op = r[i]
            paths.setdefault((k, op), []).append(
                f"M{px(tx * tile):.1f} {py((ty + 1) * tile):.1f}h{(j - i + 1) * w:.1f}v{w:.1f}h{-(j - i + 1) * w:.1f}z")
            i = j + 1
    for (k, op), d in sorted(paths.items()):
        b += f'<path d="{"".join(d)}" fill="{C[k]}" fill-opacity="{op / 4:.2f}" shape-rendering="crispEdges"/>'
    # Macros, and a label over each group of them.
    groups = {}
    for n, mx0, my0, mx1, my1 in macros:
        b += rect(px(mx0), py(my1), (mx1 - mx0) * S, (my1 - my0) * S,
                  'fill="#e4e7eb" stroke="#52606d" stroke-width="0.6"')
        g = next(g for g, p in MACROS if re.search(p, n))
        gb = groups.setdefault(g, [mx0, my0, mx1, my1])
        groups[g] = [min(gb[0], mx0), min(gb[1], my0), max(gb[2], mx1), max(gb[3], my1)]
    for g, (gx0, gy0, gx1, gy1) in groups.items():
        cx, cy = (px(gx0) + px(gx1)) / 2, (py(gy0) + py(gy1)) / 2
        rot = f' transform="rotate(-90 {cx:.1f} {cy:.1f})"' if gy1 - gy0 > gx1 - gx0 else ""
        for c in ("m h", "m"):
            b += f'<text class="{c}" x="{cx:.1f}" y="{cy + 4:.1f}" text-anchor="middle"{rot}>{t[g]}</text>'
    # Scale bar and legend.
    lx = PAD + DIE + 30
    b += f'<path d="M{lx},{PAD + 10} L{lx + CONF["scale_um"] * dbu * S},{PAD + 10}" stroke="#3e4c59" stroke-width="2"/>'
    b += f'<text x="{lx}" y="{PAD + 30}">{CONF["scale_label"]}</text>'
    for i, k in enumerate(list(C) + ["sram"]):
        y = PAD + 60 + 26 * i
        fill = 'fill="#e4e7eb" stroke="#52606d" stroke-width="0.6"' if k == "sram" else f'fill="{C[k]}"'
        b += rect(lx, y, 16, 16, fill) + f'<text x="{lx + 24}" y="{y + 13}">{t[k]}</text>'
    w, h = round(lx + LEG - 30), round(PAD * 2 + DIE)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}">'
            + STYLE + f'<rect width="{w}" height="{h}" fill="#fff"/>' + b + "</svg>\n")


for lang, t in L.items():
    sfx = "" if lang == "en" else ".ja"
    open(f"{OUT}/floorplan{CONF['suffix']}{sfx}.svg", "w").write(draw(t))
