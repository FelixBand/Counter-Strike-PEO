#!/usr/bin/env python3
"""Draw images/props.png, the picture of the barrels and boxes (engine/props.lua). Own drawing, no game files needed; needs numpy and Pillow.

    python dev-tools/bake_props.py

256 x 128: the left half is a side of the crate, the right half the barrel's side unrolled (grey green above, the red explosive one below).
"""
from pathlib import Path

import numpy as np
from PIL import Image

rng = np.random.default_rng(16)
W, H = 256, 128
img = np.zeros((H, W, 3))


def paint(x0, y0, x1, y1, colour, grain=0.06):
    noise = 1 + grain * rng.standard_normal((y1 - y0, x1 - x0, 1))
    img[y0:y1, x0:x1] = np.array(colour) * noise


# the crate: seven planks, a frame and a diagonal
for i in range(7):
    a, b = i * 128 // 7, (i + 1) * 128 // 7
    paint(0, a, 128, b, np.array((124, 92, 56)) * rng.uniform(0.85, 1.05))
    img[a:b, 0:128] *= 1 + 0.05 * np.sin(np.arange(b - a)[:, None, None] * 2.1 + rng.uniform(0, 6))      # the grain of the wood
    img[a:a + 2, 0:128] *= 0.55
yy, xx = np.mgrid[0:128, 0:128]
beam = np.abs(xx - yy) < 11
img[:, :128][beam] = np.array((138, 104, 64)) * (1 + 0.05 * rng.standard_normal((beam.sum(), 1)))
img[:, :128][(np.abs(xx - yy) >= 11) & (np.abs(xx - yy) < 14)] *= 0.55
edge = np.minimum(np.minimum(xx, 127 - xx), np.minimum(yy, 127 - yy))
frame = edge < 15
img[:, :128][frame] = np.array((146, 110, 68)) * (1 + 0.05 * rng.standard_normal((frame.sum(), 1)))
img[:, :128][(edge >= 15) & (edge < 18)] *= 0.5
img[:, :128][edge < 2] *= 0.6
for cx in (8, 119):
    for cy in (8, 119):
        img[cy - 2:cy + 2, cx - 2:cx + 2] = (50, 46, 42)                                                # nails

# the barrels: light from one side, two ribs, dirt; a warning band on the explosive one
for top, colour in ((0, (92, 104, 88)), (64, (150, 40, 30))):
    paint(128, top, 256, top + 64, colour, 0.05)
    if top:
        paint(128, top + 26, 256, top + 40, (206, 170, 52), 0.05)
        for x in range(128, 256):
            for y in range(top + 26, top + 40):
                if (x + y) % 16 < 7:
                    img[y, x] = (34, 32, 30)
    img[top:top + 64, 128:256] *= (0.82 + 0.3 * np.cos(np.linspace(0, 2 * np.pi, 128)))[None, :, None]
    for rib in (20, 44):
        img[top + rib - 2:top + rib, 128:256] *= 1.3
        img[top + rib:top + rib + 2, 128:256] *= 0.6
    img[top:top + 2, 128:256] *= 0.7
    img[top + 54:top + 64, 128:256] *= np.linspace(1, 0.65, 10)[:, None, None]

out = Path(__file__).resolve().parents[1] / 'Counter-Strike' / 'images' / 'props.png'
Image.fromarray(np.clip(img, 0, 255).astype(np.uint8)).save(out, optimize=True)
print(out.name, out.stat().st_size, 'bytes')
