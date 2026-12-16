# Blend the per-layer renders of gds_image.py into the layout figures:
#   python3 layout.py <dir> <images.json>
# Each layer is averaged down to its coverage and added in its color. On the
# whole die a layer that is dense everywhere tints the cells evenly, and one
# that varies (the upper metal over the congested logic, the vias in the
# macros) stands out.
import json
import sys
import numpy as np
from PIL import Image

N = 1200

d, conf = sys.argv[1], json.load(open(sys.argv[2]))
for fig, (view, layers) in conf["figures"].items():
    out = np.zeros((N, N, 3), np.float32)
    for name, color, weight, gamma in layers:
        im = Image.open(f"{d}/{view}_{name}.png").convert("L").resize((N, N), Image.BOX)
        cover = np.asarray(im, np.float32) / 255
        c = int(color, 16)
        rgb = np.array([c >> 16, c >> 8 & 255, c & 255], np.float32) / 255
        out += (cover ** gamma)[..., None] * weight * rgb
    Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8)).save(f"{d}/{fig}{conf['suffix']}.png")
