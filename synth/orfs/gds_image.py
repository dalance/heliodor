# Render a GDS for the book, run with KLayout's Python:
#   python3 gds_image.py <gds> <lyp> <out dir> <mx> <my> <cx> <cy>
# layout.png        the whole die, signal routing only (Metal2-5, one color each)
# layout_macro.png  120 um around the lower left corner (mx, my in um) of a
#                   macro, the layers up to Metal3
# layout_cells.png  30 um around (cx, cy), the transistors of the logic cells
#                   without the filler and decap cells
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


# Show only the given (layer, datatype)s, in a solid color or, for None, in the
# platform's style.
def show(spec):
    view.load_layer_props(lyp)
    it = view.begin_layers()
    while not it.at_end():
        p = it.current()
        s = spec.get((p.source_layer, p.source_datatype), False)
        p.visible = s is not False
        if s:
            p.fill_color = p.frame_color = s
            p.dither_pattern = 0
        it.next()


METAL2, METAL3, METAL4, METAL5 = (10, 0), (30, 0), (50, 0), (67, 0)
ACTIV, GATPOLY, CONT, NWELL = (1, 0), (5, 0), (6, 0), (31, 0)
METAL1, VIA1, VIA2, BOUNDARY = (8, 0), (19, 0), (29, 0), (189, 0)

show({METAL2: 0x4a7fc1, METAL3: 0x5a9a4a, METAL4: 0xd4813a, METAL5: 0xc15050})
view.zoom_fit()
view.save_image(f"{out}/layout.png", 1200, 1200)

show({k: None for k in [ACTIV, GATPOLY, CONT, METAL1, VIA1, METAL2, VIA2, METAL3, BOUNDARY]})
view.zoom_box(db.DBox(mx - 90, my - 75, mx + 30, my + 45))
view.save_image(f"{out}/layout_macro.png", 1200, 1200)

ly = view.cellview(0).layout()
for name in [c.name for c in ly.each_cell() if re.match(r"sg13g2_(fill|decap|antenna)", c.name)]:
    ly.delete_cell(ly.cell(name).cell_index())
show({k: None for k in [NWELL, ACTIV, GATPOLY, CONT]})
view.zoom_box(db.DBox(cx - 15, cy - 15, cx + 15, cy + 15))
view.save_image(f"{out}/layout_cells.png", 1200, 1200)
