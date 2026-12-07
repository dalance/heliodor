# Render a GDS for the book, run with KLayout's Python:
#   python3 gds_image.py <gds> <lyp> <out dir> <mx> <my> <cx> <cy>
# Writes <view>_<layer>.png, one layer in white each, without the filler and
# decap cells; layout.py blends them into the figures. The views:
#   die    the whole die
#   macro  120 um around the lower left corner (mx, my in um) of a macro
#   cells  30 um around (cx, cy)
import re
import sys
import klayout.db as db
import klayout.lay as lay

gds, lyp, out = sys.argv[1:4]
mx, my, cx, cy = map(float, sys.argv[4:8])
view = lay.LayoutView()
view.set_config("background-color", "#000000")
view.set_config("grid-visible", "false")
view.set_config("text-visible", "false")
view.load_layout(gds, True)
view.max_hier()
view.load_layer_props(lyp)
ly = view.cellview(0).layout()
for name in [c.name for c in ly.each_cell() if re.match(r"sg13g2_(fill|decap|antenna)", c.name)]:
    ly.delete_cell(ly.cell(name).cell_index())

LAYERS = {
    "activ": (1, 0), "gatpoly": (5, 0), "cont": (6, 0), "metal2": (10, 0),
    "via3": (49, 0), "via4": (66, 0), "metal5": (67, 0), "topvia1": (125, 0),
}
ZOOM = ["activ", "gatpoly", "cont", "metal2", "via4"]
VIEWS = [
    ("die", None, 4800, ["activ", "metal5", "via3", "via4", "topvia1"]),
    ("macro", db.DBox(mx - 90, my - 75, mx + 30, my + 45), 2400, ZOOM),
    ("cells", db.DBox(cx - 15, cy - 15, cx + 15, cy + 15), 2400, ZOOM),
]
for name, box, size, layers in VIEWS:
    if box:
        view.zoom_box(box)
    else:
        view.zoom_fit()
    for layer in layers:
        it = view.begin_layers()
        while not it.at_end():
            p = it.current()
            p.visible = (p.source_layer, p.source_datatype) == LAYERS[layer]
            p.fill_color = p.frame_color = 0xffffff
            p.dither_pattern = 0
            it.next()
        view.save_image(f"{out}/{name}_{layer}.png", size, size)
