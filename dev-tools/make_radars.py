#!/usr/bin/env python3
"""Draw the big radar images the circular minimap scrolls over (images/maps/<map>/radar_hi.png), from the converted maps.

    python dev-tools/make_radars.py

No BSP needed: the navigation rectangles and the radar scale are read back out of maps/<map>/world.txt. The picture is drawn exactly
like bsp2port.py's radar.png (darker = lower, lighter = higher) but 4x as big, and with the same layout, so script.lua can use
the same coordinates for both.
"""
import math
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1] / 'Counter-Strike'
FACTOR = 4                                                      # must match RADAR_HI in script.lua
round = lambda v: int(v + 0.5)


def read(path):
    nav, meta, section = [], None, None
    lines = path.read_text().split('\n')
    any_nav = any(l.strip() == '@nav' and i + 1 < len(lines) and lines[i + 1].strip() and not lines[i + 1].startswith('@') for i, l in enumerate(lines))
    for line in lines:
        if line.startswith('@'):
            section = line[1:].strip()
        elif line.strip() and section in ('nav', 'radar') and (section == 'nav' or not any_nav):
            f = line.split()
            nav.append(([float(v) for v in f[:8]]))
        elif line.strip() and section == 'meta' and meta is None:
            meta = [float(v) for v in line.split()[:3]]
    return nav, meta


def draw(nav, meta, path):
    w, h, scale = meta
    size = (round(w * scale) * FACTOR, round(h * scale) * FACTOR)      # same rounding as bsp_world.lua (radarW)
    k, ss = scale * FACTOR, 2
    img = Image.new('RGBA', (size[0] * ss, size[1] * ss), (6, 30, 6, 160))
    dr = ImageDraw.Draw(img)
    zs = [a[6] for a in nav]                                   # corner heights: lo-lo is the third one
    lo, hi = min(zs), max(zs)
    for a in sorted(nav, key=lambda a: a[6]):
        t = (a[6] - lo) / max(hi - lo, 1)
        col = (int(30 + 60 * t), int(90 + 120 * t), int(30 + 60 * t), 225)
        dr.rectangle([a[0] * k * ss, a[1] * k * ss, a[2] * k * ss, a[3] * k * ss], fill=col)
    img.resize(size, Image.LANCZOS).save(path, optimize=True)
    return size


for world in sorted((ROOT / 'maps').glob('*/world.txt')):
    name = world.parent.name
    nav, meta = read(world)
    out = ROOT / 'images' / 'maps' / name / 'radar_hi.png'
    if not nav or not meta or not out.parent.exists():
        print(name, 'skipped')
        continue
    size = draw(nav, meta, out)
    print(f'{name}: {size[0]}x{size[1]}, {out.stat().st_size // 1024} KB')
