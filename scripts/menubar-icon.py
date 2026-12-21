"""Makes the menu-bar icon from the app icon: the rabbit's head with the mask, without the file.

Run from the repo:  uv run --with pillow --with scipy --with numpy python scripts/menubar-icon.py
Writes assets/menubar.png (18 pt high) and assets/menubar@2x.png.
"""
import numpy as np
from PIL import Image
from scipy import ndimage

im = Image.open("assets/icon-1024.png").convert("RGBA")
c = np.asarray(im.crop((200, 150, 830, 628))).copy()  # ears to grin, above the file
# Background: light pixels connected to the top, left or right edge. Not the bottom: the face is cut there.
labels, _ = ndimage.label(c[..., :3].mean(axis=2) > 200)
edge = set(labels[0, :]) | set(labels[:, 0]) | set(labels[:, -1])
c[np.isin(labels, [l for l in edge if l]), 3] = 0
# The top edge of the file peeks in at the bottom right. Paint it as face.
region = c[455:, 395:495]
region[(region[..., :3].mean(axis=2) < 200) & (region[..., 3] > 0)] = [255, 255, 255, 255]
head = Image.fromarray(c)
for scale, name in ((1, "menubar.png"), (2, "menubar@2x.png")):
    height = 18 * scale
    head.resize((round(head.width * height / head.height), height), Image.LANCZOS).save(f"assets/{name}")
