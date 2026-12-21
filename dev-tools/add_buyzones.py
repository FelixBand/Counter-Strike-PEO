#!/usr/bin/env python3
"""Add the buy zones (func_buyzone brushes) to maps that were converted before bsp2port.py exported them.

    python dev-tools/add_buyzones.py <folder with .bsp files> [map names...]

Appends (or replaces) a @buyzones section at the end of maps/<name>/world.txt: one row per zone, "team x0 y0 z0 x1 y1 z1" in port
space. team is -1 for both sides, 0 for Terrorists, 1 for Counter-Terrorists (the func_buyzone "team" key is 0 any, 1 T, 2 CT).
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from bsp2port import Bsp, ROOT, buy_zone_rows        # noqa: E402

src, only = Path(sys.argv[1]), set(sys.argv[2:])
for path in sorted(src.rglob('*.bsp')):
    name = path.stem.lower()
    world = ROOT / 'maps' / name / 'world.txt'
    if (only and name not in only) or not world.exists():
        continue
    bsp = Bsp(path)
    x0, y0, _, x1, y1, _ = bsp.models[0][:6]
    ox, oy = 64 - x0, y1 + 64
    rows = buy_zone_rows(bsp, ox, oy)
    text = world.read_text()
    cut = text.find('@buyzones')
    if cut >= 0:
        text = text[:cut]
    text = text.rstrip('\n') + '\n@buyzones\n' + ''.join(' '.join(str(v) for v in r) + '\n' for r in rows)
    world.write_text(text)
    print(f'{name}: {len(rows)} buy zone(s)')
