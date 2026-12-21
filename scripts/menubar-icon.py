"""Makes the menu-bar icon from the app icon: the whole rabbit, without the rounded square behind it.

Run from the repo:  uv run --with pillow --with scipy --with numpy python scripts/menubar-icon.py
Writes assets/menubar.png (20 pt high) and assets/menubar@2x.png.
"""
import numpy as np
from PIL import Image
from scipy import ndimage

HEIGHT = 20  # points. The menu bar is 24.

im = Image.open("assets/icon-1024.png").convert("RGBA")
c = np.asarray(im.crop((205, 155, 820, 870))).copy()  # the rabbit and its file, nothing cut
# Background: light pixels connected to the edge. The rabbit's outline keeps its inside white.
labels, _ = ndimage.label(c[..., :3].mean(axis=2) > 200)
edge = set(labels[0, :]) | set(labels[-1, :]) | set(labels[:, 0]) | set(labels[:, -1])
c[np.isin(labels, [l for l in edge if l]), 3] = 0
rabbit = Image.fromarray(c)
for scale, name in ((1, "menubar.png"), (2, "menubar@2x.png")):
    height = HEIGHT * scale
    rabbit.resize((round(rabbit.width * height / rabbit.height), height), Image.LANCZOS).save(f"assets/{name}")
