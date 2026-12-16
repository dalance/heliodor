# Render a GDS for the book, run with KLayout's Python:
#   python3 gds_image.py <gds> <images.json> <out dir> <mx> <my> <cx> <cy>
# Writes <view>_<layer>.png, one layer in white each, without the filler and
# decap cells; layout.py blends them into the figures. The views the figures
# of images.json use:
#   die    the whole die
#   macro  a box around the lower left corner (mx, my in um) of a macro
#   cells  a square around (cx, cy)
import json
import re
import sys
import klayout.db as db
import klayout.lay as lay

gds, conf, out = sys.argv[1:4]
mx, my, cx, cy = map(float, sys.argv[4:8])
conf = json.load(open(conf))
view = lay.LayoutView()
view.set_config("background-color", "#000000")
view.set_config("grid-visible", "false")
view.set_config("text-visible", "false")
view.load_layout(gds, True)
view.max_hier()
view.load_layer_props(conf["lyp"])
ly = view.cellview(0).layout()
for name in [c.name for c in ly.each_cell() if re.match(conf["skip_cells"], c.name)]:
    ly.delete_cell(ly.cell(name).cell_index())

used = {}
for v, layers in conf["figures"].values():
    used.setdefault(v, set()).update(l[0] for l in layers)
for name, layers in used.items():
    v = conf["views"][name]
    if name == "macro":
        x0, y0, x1, y1 = v["box"]
        view.zoom_box(db.DBox(mx + x0, my + y0, mx + x1, my + y1))
    elif name == "cells":
        h = v["half"]
        view.zoom_box(db.DBox(cx - h, cy - h, cx + h, cy + h))
    else:
        view.zoom_fit()
    for layer in sorted(layers):
        it = view.begin_layers()
        while not it.at_end():
            p = it.current()
            p.visible = [p.source_layer, p.source_datatype] == conf["layers"][layer]
            p.fill_color = p.frame_color = 0xffffff
            p.dither_pattern = 0
            it.next()
        view.save_image(f"{out}/{name}_{layer}.png", v["size"], v["size"])
