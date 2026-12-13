# Blend the per-layer renders of gds_image.py into the layout figures:
#   python3 layout.py <dir>
# Each layer is averaged down to its coverage and added in its color. On the
# whole die a layer that is dense everywhere tints the cells evenly, and one
# that varies (Metal5 over the congested logic, Via3 in the macros) stands out.
import sys
import numpy as np
from PIL import Image

N = 1200
ZOOM = [("activ", 0x2e9d4f, 0.5, 1.0), ("gatpoly", 0xe04040, 0.55, 1.0),
        ("cont", 0xffffff, 0.5, 1.0), ("metal2", 0x4a7fe0, 0.45, 1.0),
        ("via4", 0xe0c050, 0.5, 1.0)]
FIGURES = {
    "layout": ("die", [("activ", 0x2e9d4f, 0.45, 1.0), ("metal5", 0xe04040, 0.55, 1.5),
                       ("via3", 0x4a7fe0, 0.6, 1.0), ("via4", 0xe0c050, 0.5, 1.0),
                       ("topvia1", 0xffffff, 0.5, 1.0)]),
    "layout_macro": ("macro", ZOOM),
    "layout_cells": ("cells", ZOOM),
}

d = sys.argv[1]
for fig, (view, layers) in FIGURES.items():
    out = np.zeros((N, N, 3), np.float32)
    for name, color, weight, gamma in layers:
        im = Image.open(f"{d}/{view}_{name}.png").convert("L").resize((N, N), Image.BOX)
        cover = np.asarray(im, np.float32) / 255
        rgb = np.array([color >> 16, color >> 8 & 255, color & 255], np.float32) / 255
        out += (cover ** gamma)[..., None] * weight * rgb
    Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8)).save(f"{d}/{fig}.png")
